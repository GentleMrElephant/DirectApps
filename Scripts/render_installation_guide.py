"""Render the offline installation guide for the app bundle or DMG root."""
import argparse
import html
from pathlib import Path
import re


def render(template, version, architecture, installer_url, installer_label):
    labels = {"arm64": "Apple 芯片 Mac（arm64）", "x86_64": "Intel Mac（x86_64，尚未跨机实测）"}
    if architecture not in labels:
        raise ValueError("Unsupported package architecture")
    values = dict(VERSION=version, ARCH_LABEL=labels[architecture],
                  INSTALLER_URL=installer_url, INSTALLER_LABEL=installer_label)
    for key, value in values.items():
        template = template.replace("@@" + key + "@@", html.escape(value, quote=True))
    if re.search(r"@@[A-Z_]+@@", template):
        raise ValueError("Unresolved installation-guide placeholders")
    return template


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--version", required=True)
    parser.add_argument("--architecture", required=True)
    parser.add_argument("--installer-url", required=True)
    parser.add_argument("--installer-label", default="打开随包的 ProxyBridge 官方安装器")
    args = parser.parse_args()
    template = Path(__file__).resolve().parents[1] / "Packaging/开始安装.template.html"
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(render(template.read_text(), args.version, args.architecture,
                                  args.installer_url, args.installer_label), encoding="utf-8")


if __name__ == "__main__":
    main()
