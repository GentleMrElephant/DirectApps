from html.parser import HTMLParser
import importlib.util
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("guide", ROOT / "Scripts/render_installation_guide.py")
guide = importlib.util.module_from_spec(spec)
spec.loader.exec_module(guide)
TEMPLATE = (ROOT / "Packaging/开始安装.template.html").read_text()


class Page(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links = []
        self.ids = set()
        self.scripts = []

    def handle_starttag(self, tag, attrs):
        fields = dict(attrs)
        if "id" in fields:
            self.ids.add(fields["id"])
        if tag == "a":
            self.links.append(fields.get("href", ""))
        if tag == "script":
            self.scripts.append(fields)


class InstallationGuideTests(unittest.TestCase):
    def test_community_architecture_and_manual_approval_are_explicit(self):
        content = guide.render(TEMPLATE, "0.3.7", "arm64", "依赖安装器/official.pkg", "打开官方安装器")
        self.assertNotIn("@@", content)
        self.assertIn("Apple 芯片 Mac（arm64）", content)
        self.assertIn("社区未公证", content)
        self.assertIn("仍要打开", content)
        self.assertIn("卸载前必须先恢复原代理", content)
        self.assertNotIn("xattr", content)
        self.assertNotIn("spctl --master-disable", content)

    def test_offline_guide_contains_no_automatic_actions(self):
        page = Page()
        page.feed(guide.render(TEMPLATE, "0.3.7", "arm64", "Installers/official.pkg", "打开安装器"))
        self.assertEqual(page.scripts, [])
        self.assertTrue({"approval", "permissions", "recover", "use"}.issubset(page.ids))
        self.assertIn("Installers/official.pkg", page.links)
        self.assertFalse(any(url.startswith(("javascript:", "data:", "http:")) for url in page.links))

    def test_architecture_is_not_silently_assumed(self):
        intel = guide.render(TEMPLATE, "0.3.7", "x86_64", "installer.pkg", "安装")
        self.assertIn("尚未跨机实测", intel)
        with self.assertRaises(ValueError):
            guide.render(TEMPLATE, "0.3.7", "universal-unknown", "installer.pkg", "安装")

    def test_template_values_are_escaped(self):
        result = guide.render("@@VERSION@@ @@ARCH_LABEL@@ @@INSTALLER_URL@@", '<img src=x>',
                              "arm64", 'a" onclick="bad', "安装")
        self.assertNotIn("<img", result)
        self.assertIn("&quot;", result)


if __name__ == "__main__":
    unittest.main()
