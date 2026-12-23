#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
    echo 'Skipping macOS keychain tests on a non-macOS host.'
    exit 0
fi

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR="$(mktemp -d)"
cleanup() {
    rm -f "${TEST_DIR}/ssh" "${TEST_DIR}/security" "${TEST_DIR}/ssh.log" \
        "${TEST_DIR}/security.log" "${TEST_DIR}/output" "${TEST_DIR}/key.pem" \
        "${TEST_DIR}/certificate.pem" "${TEST_DIR}/wrong-key.pem" \
        "${TEST_DIR}/wrong-certificate.pem" "${TEST_DIR}/openssl.cnf"
    rmdir "${TEST_DIR}"
}
trap cleanup EXIT

cat > "${TEST_DIR}/openssl.cnf" <<'EOF'
[req]
distinguished_name = dn
x509_extensions = extensions
prompt = no
[dn]
CN = aether-print.speedport.ip
[extensions]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = DNS:aether-print.speedport.ip
EOF
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -config "${TEST_DIR}/openssl.cnf" \
    -keyout "${TEST_DIR}/key.pem" -out "${TEST_DIR}/certificate.pem" > /dev/null 2>&1
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj '/CN=localhost' \
    -keyout "${TEST_DIR}/wrong-key.pem" -out "${TEST_DIR}/wrong-certificate.pem" > /dev/null 2>&1

cat > "${TEST_DIR}/ssh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${TEST_DIR}/ssh.log"
if [[ "${FAIL_SSH:-false}" == true ]]; then
    echo 'Simulated SSH failure' >&2
    exit 1
fi
case "${*: -1}" in
    'hostname -s') printf '%s\n' "${MOCK_HOSTNAME:-aether-print}" ;;
    getent*)
        printf '%s STREAM test\n' "${MOCK_RESOLVED_ADDRESS:-192.168.2.227}"
        ;;
    'ip -o -4 addr show scope global')
        printf '2: wlan0    inet 192.168.2.227/24 scope global wlan0\n'
        ;;
    openssl*)
        printf 'CONNECTED\n'
        if [[ "${EMPTY_CERT:-false}" != true ]]; then
            if [[ "${*: -1}" == *127.0.0.1:631* ]]; then
                cat "${TEST_DIR}/wrong-certificate.pem"
            else
                cat "${TEST_DIR}/certificate.pem"
            fi
        fi
        ;;
    *) echo 'Unexpected SSH command' >&2; exit 1 ;;
esac
EOF
cat > "${TEST_DIR}/security" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    verify-cert) exec /usr/bin/security "$@" ;;
    login-keychain) printf '    "/Users/example/Library/Keychains/Test Login.keychain-db"\n' ;;
    add-trusted-cert) printf 'arg:%s\n' "$@" >> "${TEST_DIR}/security.log" ;;
    *) echo 'Unexpected security command' >&2; exit 1 ;;
esac
EOF
chmod +x "${TEST_DIR}/ssh" "${TEST_DIR}/security"
export TEST_DIR
export PATH="${TEST_DIR}:${PATH}"

bash "${REPO_DIR}/scripts/trust-cups-cert.sh" --host aether-print --dry-run > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/security.log" ]]
grep -Fq 'No keychain trust was changed' "${TEST_DIR}/output"
grep -Fq -- '-o StrictHostKeyChecking=yes aether-print' "${TEST_DIR}/ssh.log"
grep -Fq -- "-connect '192.168.2.227:631' -servername 'aether-print.speedport.ip'" "${TEST_DIR}/ssh.log"
grep -Fq 'at 192.168.2.227 through SSH' "${TEST_DIR}/output"

if MOCK_RESOLVED_ADDRESS=192.168.2.99 bash "${REPO_DIR}/scripts/trust-cups-cert.sh" --host aether-print --dry-run \
    > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a non-local DNS address to fail' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/security.log" ]]
grep -Fq 'does not resolve to a local IPv4 address' "${TEST_DIR}/output"

if MOCK_HOSTNAME=other bash "${REPO_DIR}/scripts/trust-cups-cert.sh" --host aether-print --dry-run \
    > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a hostname mismatch to fail' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/security.log" ]]
grep -Fq 'macOS TLS verification failed for other.speedport.ip' "${TEST_DIR}/output"

if printf 'n\n' | bash "${REPO_DIR}/scripts/trust-cups-cert.sh" --host aether-print \
    > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected declined trust to stop the script' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/security.log" ]]
grep -Fq 'No trust was added' "${TEST_DIR}/output"

printf 'y\n' | bash "${REPO_DIR}/scripts/trust-cups-cert.sh" --host aether-print > "${TEST_DIR}/output"
[[ "$(head -n 9 "${TEST_DIR}/security.log")" == \
   $'arg:add-trusted-cert\narg:-r\narg:trustRoot\narg:-p\narg:ssl\narg:-s\narg:aether-print.speedport.ip\narg:-k\narg:/Users/example/Library/Keychains/Test Login.keychain-db' ]]
if grep -Fxq 'arg:-d' "${TEST_DIR}/security.log"; then
    echo 'Trust must not be added to the administrative trust store' >&2
    exit 1
fi

rm -f "${TEST_DIR}/security.log"
bash "${REPO_DIR}/scripts/trust-cups-cert.sh" --host aether-print --chromium-compatible --dry-run \
    > "${TEST_DIR}/output"
[[ ! -e "${TEST_DIR}/security.log" ]]
grep -Fq 'without a hostname restriction' "${TEST_DIR}/output"
printf 'y\n' | bash "${REPO_DIR}/scripts/trust-cups-cert.sh" --host aether-print --chromium-compatible \
    > "${TEST_DIR}/output"
[[ "$(head -n 7 "${TEST_DIR}/security.log")" == \
   $'arg:add-trusted-cert\narg:-r\narg:trustRoot\narg:-p\narg:ssl\narg:-k\narg:/Users/example/Library/Keychains/Test Login.keychain-db' ]]
if grep -Fxq 'arg:-s' "${TEST_DIR}/security.log" || grep -Fxq 'arg:-d' "${TEST_DIR}/security.log"; then
    echo 'Chromium-compatible trust must be SSL-only and in the user trust store without a policy string' >&2
    exit 1
fi
rm -f "${TEST_DIR}/security.log"
openssl req -x509 -key "${TEST_DIR}/key.pem" -days 826 -config "${TEST_DIR}/openssl.cnf" \
    -out "${TEST_DIR}/certificate.pem" > /dev/null 2>&1
if bash "${REPO_DIR}/scripts/trust-cups-cert.sh" --host aether-print --dry-run \
    > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a certificate exceeding macOS TLS validity limits to fail' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/security.log" ]]
grep -Fq 'macOS TLS verification failed for aether-print.speedport.ip' "${TEST_DIR}/output"

if EMPTY_CERT=true bash "${REPO_DIR}/scripts/trust-cups-cert.sh" --host aether-print --dry-run \
    > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a missing certificate to fail' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/security.log" ]]
grep -Fq 'did not provide a valid certificate' "${TEST_DIR}/output"

if FAIL_SSH=true bash "${REPO_DIR}/scripts/trust-cups-cert.sh" --host aether-print --dry-run \
    > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected SSH failure to stop certificate trust' >&2
    exit 1
fi
[[ ! -e "${TEST_DIR}/security.log" ]]
