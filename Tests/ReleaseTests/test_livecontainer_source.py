import importlib.util
import plistlib
import tempfile
import unittest
import zipfile
from pathlib import Path


spec = importlib.util.spec_from_file_location(
    "livecontainer_source",
    Path(__file__).resolve().parents[2] / "scripts/livecontainer_source.py",
)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class SourceTests(unittest.TestCase):
    def test_feed_uses_main_app_and_published_asset(self):
        with tempfile.TemporaryDirectory() as directory:
            ipa = Path(directory) / "xBloom.ipa"
            info = {
                "CFBundleIdentifier": "coffee.xbloom.native",
                "CFBundleShortVersionString": "0.2.0",
                "CFBundleVersion": "11.2",
                "MinimumOSVersion": "17.0",
            }
            with zipfile.ZipFile(ipa, "w") as archive:
                archive.writestr("Payload/xBloom.app/Info.plist", plistlib.dumps(info))
                archive.writestr("Payload/xBloom.app/PlugIns/Widget.appex/Info.plist",
                                 plistlib.dumps({"CFBundleIdentifier": "wrong.extension"}))
            release = {
                "name": "Build 11.2",
                "body": "New build",
                "published_at": "2026-12-05T12:00:00Z",
                "assets": [{"name": ipa.name, "size": ipa.stat().st_size,
                            "browser_download_url": "https://example.com/xBloom.ipa"}],
            }
            feed = module.make_source(ipa, release, "owner/repo")
            app = feed["apps"][0]
            version = app["versions"][0]
            self.assertEqual(app["bundleIdentifier"], "coffee.xbloom.native")
            self.assertEqual(version["version"], "0.2.0")
            self.assertEqual(version["buildNumber"], "11.2")
            self.assertEqual(version["buildVersion"], "11.2")
            self.assertEqual(version["minOSVersion"], "17.0")
            self.assertEqual(version["date"], release["published_at"])
            self.assertEqual(version["downloadURL"], release["assets"][0]["browser_download_url"])
            self.assertEqual(version["size"], ipa.stat().st_size)
            self.assertIn("owner/repo/releases/download/livecontainer-source/", feed["sourceURL"])
            release["assets"][0]["size"] += 1
            with self.assertRaisesRegex(ValueError, "size"):
                module.make_source(ipa, release, "owner/repo")
