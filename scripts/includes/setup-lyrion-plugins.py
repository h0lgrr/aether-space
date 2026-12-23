#!/usr/bin/env python3
"""Enable the requested plugins using the local Lyrion settings form."""

import argparse
import http.cookiejar
import html.parser
import sys
import urllib.error
import urllib.parse
import urllib.request

BASE = "http://127.0.0.1:9000/"
PAGE = urllib.parse.urljoin(BASE, "settings/server/plugins.html")
PLUGINS = ("MaterialSkin", "ShairTunes2W")


class LocalRedirectsOnly(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        require_local(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def require_local(url):
    parts = urllib.parse.urlsplit(url)
    if parts.scheme != "http" or parts.hostname != "127.0.0.1" or parts.port != 9000:
        raise ValueError("Lyrion returned a non-local settings URL")


class SettingsForm(html.parser.HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.active = False
        self.found = False
        self.action = None
        self.fields = []
        self.checkboxes = {}
        self.unsupported = False

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "form" and attrs.get("id") == "settingsForm":
            if self.found:
                raise ValueError("multiple Lyrion settings forms")
            self.found = self.active = True
            self.action = attrs.get("action")
        elif self.active and tag in ("select", "textarea") and attrs.get("name"):
            self.unsupported = True
        elif self.active and tag == "input" and attrs.get("name") and "disabled" not in attrs:
            name = attrs["name"]
            kind = attrs.get("type", "text").lower()
            if kind in ("checkbox", "radio"):
                if name in PLUGINS:
                    if name in self.checkboxes or kind != "checkbox":
                        raise ValueError(f"unexpected duplicate control for {name}")
                    self.checkboxes[name] = ("checked" in attrs, attrs.get("value", "on"))
                if "checked" not in attrs:
                    return
            elif kind in ("submit", "button", "reset", "image", "file"):
                return
            default_value = "on" if kind in ("checkbox", "radio") else ""
            self.fields.append((name, attrs.get("value", default_value)))

    def handle_endtag(self, tag):
        if tag == "form" and self.active:
            self.active = False

    def validate(self):
        names = {name for name, _ in self.fields}
        if not self.found or not self.action or self.unsupported or not {"rand", "repos"} <= names:
            raise ValueError("unexpected Lyrion plugin settings form")
        for plugin in PLUGINS:
            if plugin not in self.checkboxes or not (
                f"install:{plugin}" in names or f"manual:{plugin}" in names
            ):
                raise ValueError(f"{plugin} was not found in Lyrion's plugin manager")


def read_form(opener):
    with opener.open(PAGE, timeout=90) as response:
        require_local(response.geturl())
        data = response.read().decode("utf-8")
    form = SettingsForm()
    form.feed(data)
    form.validate()
    return form


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("apply", "verify"))
    args = parser.parse_args()
    opener = urllib.request.build_opener(
        LocalRedirectsOnly(), urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar())
    )
    form = read_form(opener)
    missing = [plugin for plugin in PLUGINS if not form.checkboxes[plugin][0]]
    if args.mode == "verify":
        if missing:
            raise ValueError("plugins not active after restart: " + ", ".join(missing))
        print("Requested Lyrion plugins are active.")
        return
    if not missing:
        print("unchanged")
        return

    action = urllib.parse.urljoin(PAGE, form.action)
    require_local(action)
    fields = list(form.fields)
    fields.extend((name, form.checkboxes[name][1]) for name in missing)
    if not any(name == "saveSettings" for name, _ in fields):
        fields.append(("saveSettings", "1"))
    request = urllib.request.Request(
        action, data=urllib.parse.urlencode(fields).encode("utf-8"), method="POST"
    )
    with opener.open(request, timeout=90) as response:
        require_local(response.geturl())
        response.read()
    print("changed")


if __name__ == "__main__":
    try:
        main()
    except (OSError, UnicodeError, ValueError, urllib.error.URLError) as exc:
        print(f"Error configuring Lyrion plugins: {exc}", file=sys.stderr)
        sys.exit(1)
