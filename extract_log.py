"""Extract one `## <tag>` section from CHANGELOG.md into CHANGELOG_<tag>.md.

The release job feeds the result to action-gh-release as `body_path`. A missing
or empty section used to exit 0 with an empty file, which published a release
with a blank body while CI stayed green; it now fails the step instead so the
gap is fixed before the tag exists.
"""
import sys
from pathlib import Path


def section_body(version, changelog_text):
    """Return the body of `## <version>` ('' when the section is absent)."""
    lines = []
    found = False
    for line in changelog_text.splitlines():
        if line.startswith(f"## {version}"):
            found = True
            continue
        if found and line.startswith("## "):
            break
        if found:
            lines.append(line)
    return "\n".join(lines).strip()


def main(version, changelog_path="CHANGELOG.md", output_path=None):
    """Write the section body; return a process exit code."""
    changelog = Path(changelog_path)
    if not changelog.exists():
        print(f"Error: {changelog_path} not found")
        return 1
    body = section_body(version, changelog.read_text(encoding="utf-8"))
    if not body:
        print(f"Error: {changelog_path} has no non-empty '## {version}' section")
        return 1
    output = Path(output_path or f"CHANGELOG_{version}.md")
    output.write_text(body + "\n", encoding="utf-8")
    print(f"Changelog for {version} saved to {output}")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("Usage: python extract_log.py <version>")
        sys.exit(1)
    sys.exit(main(sys.argv[1]))
