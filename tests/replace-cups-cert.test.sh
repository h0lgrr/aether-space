#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR=$(mktemp -d)
trap 'rm -rf "${TEST_DIR}"' EXIT
mkdir "${TEST_DIR}/bin" "${TEST_DIR}/ssl"
touch "${TEST_DIR}/cups-files.conf"
sed -e "s|/etc/cups/cups-files.conf|${TEST_DIR}/cups-files.conf|" \
    -e "s|/etc/cups/ssl|${TEST_DIR}/ssl|" \
    "${REPO_DIR}/scripts/replace-cups-cert.sh" > "${TEST_DIR}/replace.sh"
cat > "${TEST_DIR}/bin/id" <<'EOF'
#!/usr/bin/env bash
printf '0\n'
EOF
cat > "${TEST_DIR}/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${TEST_DIR}/systemctl.log"
if [[ "${FAIL_RESTART:-false}" == true && ! -e "${TEST_DIR}/failed" ]]; then
    touch "${TEST_DIR}/failed"
    exit 1
fi
EOF
chmod +x "${TEST_DIR}/bin/id" "${TEST_DIR}/bin/systemctl"
export TEST_DIR
export PATH="${TEST_DIR}/bin:${PATH}"

name=aether-print.speedport.ip
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/CN=${name}" \
    -keyout "${TEST_DIR}/ssl/${name}.key" -out "${TEST_DIR}/ssl/${name}.crt" >/dev/null 2>&1
cp "${TEST_DIR}/ssl/${name}.crt" "${TEST_DIR}/original.crt"
cp "${TEST_DIR}/ssl/${name}.key" "${TEST_DIR}/original.key"
fingerprint=$(openssl x509 -in "${TEST_DIR}/original.crt" -noout -sha256 -fingerprint)
fingerprint=${fingerprint#*=}

if bash "${TEST_DIR}/replace.sh" "${name}" \
    '00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00' \
    > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a fingerprint mismatch to stop replacement' >&2
    exit 1
fi
cmp "${TEST_DIR}/original.crt" "${TEST_DIR}/ssl/${name}.crt"
[[ ! -e "${TEST_DIR}/systemctl.log" ]]

printf 'ServerKeychain /other/location\n' > "${TEST_DIR}/cups-files.conf"
if bash "${TEST_DIR}/replace.sh" "${name}" "${fingerprint}" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a non-default CUPS certificate directory to stop replacement' >&2
    exit 1
fi
cmp "${TEST_DIR}/original.crt" "${TEST_DIR}/ssl/${name}.crt"
[[ ! -e "${TEST_DIR}/systemctl.log" ]]
: > "${TEST_DIR}/cups-files.conf"

if FAIL_RESTART=true bash "${TEST_DIR}/replace.sh" "${name}" "${fingerprint}" \
    > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a CUPS restart failure to stop replacement' >&2
    exit 1
fi
cmp "${TEST_DIR}/original.crt" "${TEST_DIR}/ssl/${name}.crt"
cmp "${TEST_DIR}/original.key" "${TEST_DIR}/ssl/${name}.key"
grep -Fq 'Previous CUPS certificate and key restored' "${TEST_DIR}/output"

bash "${TEST_DIR}/replace.sh" "${name}" "${fingerprint}" > "${TEST_DIR}/output" 2>&1
if cmp -s "${TEST_DIR}/original.crt" "${TEST_DIR}/ssl/${name}.crt"; then
    echo 'Expected a new CUPS certificate' >&2
    exit 1
fi
grep -Fq 'Previous certificate and private key saved in' "${TEST_DIR}/output"
backup=$(sed -n 's/^Previous certificate and private key saved in \(.*\)\.$/\1/p' "${TEST_DIR}/output")
cmp "${TEST_DIR}/original.crt" "${backup}/certificate.crt"
cmp "${TEST_DIR}/original.key" "${backup}/private.key"
openssl verify -check_ss_sig -CAfile "${TEST_DIR}/ssl/${name}.crt" "${TEST_DIR}/ssl/${name}.crt" >/dev/null
openssl x509 -in "${TEST_DIR}/ssl/${name}.crt" -noout -checkend 34214400 >/dev/null
if openssl x509 -in "${TEST_DIR}/ssl/${name}.crt" -noout -checkend 34387200 >/dev/null; then
    echo 'Expected the new certificate to expire before 398 days' >&2
    exit 1
fi
openssl x509 -in "${TEST_DIR}/ssl/${name}.crt" -noout -text | grep -Fq "DNS:${name}"
if [[ "$(uname -s)" == Darwin ]]; then
    security verify-cert -c "${TEST_DIR}/ssl/${name}.crt" -r "${TEST_DIR}/ssl/${name}.crt" \
        -p ssl -n "${name}" -N -L >/dev/null
fi

new_fingerprint=$(openssl x509 -in "${TEST_DIR}/ssl/${name}.crt" -noout -sha256 -fingerprint)
new_fingerprint=${new_fingerprint#*=}
cp "${TEST_DIR}/ssl/${name}.crt" "${TEST_DIR}/new.crt"
if bash "${TEST_DIR}/replace.sh" --ensure "${name}" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected an unmanaged certificate to require fingerprint adoption' >&2
    exit 1
fi
bash "${TEST_DIR}/replace.sh" --ensure "${name}" "${new_fingerprint}" > "${TEST_DIR}/output" 2>&1
grep -Fq 'Adopted the existing CUPS certificate without replacing it' "${TEST_DIR}/output"
cmp "${TEST_DIR}/new.crt" "${TEST_DIR}/ssl/${name}.crt"
[[ -f "${TEST_DIR}/ssl/.aether-managed-${name}.sha256" ]]
bash "${TEST_DIR}/replace.sh" --ensure "${name}" > "${TEST_DIR}/output" 2>&1
cmp "${TEST_DIR}/new.crt" "${TEST_DIR}/ssl/${name}.crt"
grep -Fq 'no replacement needed' "${TEST_DIR}/output"

cp "${TEST_DIR}/original.crt" "${TEST_DIR}/ssl/${name}.crt"
if bash "${TEST_DIR}/replace.sh" --ensure "${name}" > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a changed managed certificate to stop setup' >&2
    exit 1
fi
cmp "${TEST_DIR}/original.crt" "${TEST_DIR}/ssl/${name}.crt"
grep -Fq 'changed outside setup' "${TEST_DIR}/output"

short_name=short.example.test
cp "${TEST_DIR}/original.crt" "${TEST_DIR}/ssl/${short_name}.crt"
cp "${TEST_DIR}/original.key" "${TEST_DIR}/ssl/${short_name}.key"
rm -f "${TEST_DIR}/failed"
if FAIL_RESTART=true bash "${TEST_DIR}/replace.sh" --ensure "${short_name}" "${fingerprint}" \
    > "${TEST_DIR}/output" 2>&1; then
    echo 'Expected a managed renewal restart failure to be reported' >&2
    exit 1
fi
cmp "${TEST_DIR}/original.crt" "${TEST_DIR}/ssl/${short_name}.crt"
[[ "$(< "${TEST_DIR}/ssl/.aether-managed-${short_name}.sha256")" == "${fingerprint//:/}" ]]
bash "${TEST_DIR}/replace.sh" --ensure "${short_name}" > "${TEST_DIR}/output" 2>&1
if cmp -s "${TEST_DIR}/original.crt" "${TEST_DIR}/ssl/${short_name}.crt"; then
    echo 'Expected a certificate near expiry to be renewed' >&2
    exit 1
fi
renewed=$(openssl x509 -in "${TEST_DIR}/ssl/${short_name}.crt" -noout -sha256 -fingerprint)
renewed=${renewed#*=}
[[ "$(< "${TEST_DIR}/ssl/.aether-managed-${short_name}.sha256")" == "${renewed//:/}" ]]
grep -Fq 'Clients must verify and trust the new certificate again' "${TEST_DIR}/output"

limit_name=limit.example.test
openssl req -x509 -newkey rsa:2048 -nodes -days 31 -subj "/CN=${limit_name}" \
    -keyout "${TEST_DIR}/ssl/${limit_name}.key" -out "${TEST_DIR}/ssl/${limit_name}.crt" >/dev/null 2>&1
limit_fingerprint=$(openssl x509 -in "${TEST_DIR}/ssl/${limit_name}.crt" -noout -sha256 -fingerprint)
limit_fingerprint=${limit_fingerprint#*=}
cp "${TEST_DIR}/ssl/${limit_name}.crt" "${TEST_DIR}/limit.crt"
bash "${TEST_DIR}/replace.sh" --ensure "${limit_name}" "${limit_fingerprint}" > "${TEST_DIR}/output" 2>&1
cmp "${TEST_DIR}/limit.crt" "${TEST_DIR}/ssl/${limit_name}.crt"
grep -Fq 'no replacement needed' "${TEST_DIR}/output"

bash "${TEST_DIR}/replace.sh" --ensure fresh.example.test > "${TEST_DIR}/output" 2>&1
[[ -f "${TEST_DIR}/ssl/fresh.example.test.crt" && -f "${TEST_DIR}/ssl/fresh.example.test.key" &&
   -f "${TEST_DIR}/ssl/.aether-managed-fresh.example.test.sha256" ]]
