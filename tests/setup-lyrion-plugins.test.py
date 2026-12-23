#!/usr/bin/env python3
import contextlib
import importlib.util
import io
import pathlib
import sys
import unittest
import unittest.mock
import urllib.parse

sys.dont_write_bytecode = True
path = pathlib.Path(__file__).resolve().parents[1] / "scripts/includes/setup-lyrion-plugins.py"
spec = importlib.util.spec_from_file_location("lyrion_plugins", path)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

FORM = """
<form id="settingsForm" action="/settings/server/plugins.html?csrf=ok" method="post">
<input type="hidden" name="rand" value="token">
<input type="hidden" name="pageAntiCSRFToken" value="csrf-token">
<input type="hidden" name="saveSettings" value="1">
<input type="text" name="repos" value="https://example.test/one.xml">
<input type="text" name="repos" value="https://example.test/two.xml">
<input type="checkbox" name="auto" checked>
<input type="checkbox" name="Existing" checked value="Existing title">
<input type="hidden" name="install:Existing">
<input type="checkbox" name="MaterialSkin" {material} value="Material">
<input type="hidden" name="install:MaterialSkin">
<input type="checkbox" name="ShairTunes2W" {shair} value="AirPlay">
<input type="hidden" name="install:ShairTunes2W">
</form>
"""


class Response:
    def __init__(self, content):
        self.content = content.encode()

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False

    def geturl(self):
        return module.PAGE

    def read(self):
        return self.content


class Opener:
    def __init__(self, form):
        self.form = form
        self.post = None

    def open(self, request, timeout):
        if isinstance(request, str):
            return Response(self.form)
        self.post = request
        return Response("ok")


class PluginSettingsTest(unittest.TestCase):
    def run_main(self, mode, form):
        opener = Opener(form)
        with unittest.mock.patch.object(module.urllib.request, "build_opener", return_value=opener), \
             unittest.mock.patch.object(sys, "argv", ["setup-lyrion-plugins.py", mode]), \
             contextlib.redirect_stdout(io.StringIO()):
            module.main()
        return opener

    def test_enable_preserves_other_settings(self):
        opener = self.run_main("apply", FORM.format(material="", shair=""))
        params = urllib.parse.parse_qs(opener.post.data.decode(), keep_blank_values=True)
        self.assertEqual(params["repos"], ["https://example.test/one.xml", "https://example.test/two.xml"])
        self.assertEqual(params["auto"], ["on"])
        self.assertEqual(params["Existing"], ["Existing title"])
        self.assertEqual(params["MaterialSkin"], ["Material"])
        self.assertEqual(params["ShairTunes2W"], ["AirPlay"])
        self.assertEqual(params["rand"], ["token"])
        self.assertEqual(params["pageAntiCSRFToken"], ["csrf-token"])
        self.assertEqual(params["saveSettings"], ["1"])

    def test_enabled_plugins_are_not_reconfigured(self):
        opener = self.run_main("apply", FORM.format(material="checked", shair="checked"))
        self.assertIsNone(opener.post)
        self.run_main("verify", FORM.format(material="checked", shair="checked"))

    def test_missing_plugin_fails_without_posting(self):
        opener = Opener(FORM.format(material="", shair="").replace("ShairTunes2W", "OtherPlugin"))
        with unittest.mock.patch.object(module.urllib.request, "build_opener", return_value=opener), \
             unittest.mock.patch.object(sys, "argv", ["setup-lyrion-plugins.py", "apply"]):
            with self.assertRaisesRegex(ValueError, "ShairTunes2W"):
                module.main()
        self.assertIsNone(opener.post)

    def test_rejects_non_local_form_action(self):
        form = FORM.format(material="", shair="").replace(
            "/settings/server/plugins.html?csrf=ok", "https://example.test/steal"
        )
        with self.assertRaisesRegex(ValueError, "non-local"):
            self.run_main("apply", form)

    def test_verify_requires_both_plugins_active(self):
        with self.assertRaisesRegex(ValueError, "ShairTunes2W"):
            self.run_main("verify", FORM.format(material="checked", shair=""))


if __name__ == "__main__":
    unittest.main()
