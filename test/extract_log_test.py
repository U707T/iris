import importlib.util
import tempfile
import unittest
from pathlib import Path


def load_script(name):
    path = Path(__file__).resolve().parents[1] / f'{name}.py'
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


extract = load_script('extract_log')

CHANGELOG = """# Changelog

## 未发布

## v2.9.2

### 修复

* 第一条
* 第二条

## v2.9.1

* 旧版本
"""


class ExtractLogTest(unittest.TestCase):
    def test_section_body_stops_at_next_heading(self):
        body = extract.section_body('v2.9.2', CHANGELOG)
        self.assertIn('第一条', body)
        self.assertNotIn('旧版本', body)

    def test_missing_section_yields_empty_body(self):
        self.assertEqual(extract.section_body('v9.9.9', CHANGELOG), '')

    def test_release_step_fails_instead_of_publishing_empty_notes(self):
        with tempfile.TemporaryDirectory() as temporary:
            changelog = Path(temporary) / 'CHANGELOG.md'
            changelog.write_text(CHANGELOG, encoding='utf-8')
            output = Path(temporary) / 'CHANGELOG_v9.9.9.md'
            self.assertEqual(
                extract.main('v9.9.9', changelog, output), 1)
            self.assertFalse(output.exists(), '不能留下空正文给发布步骤')

    def test_writes_section_for_the_tag(self):
        with tempfile.TemporaryDirectory() as temporary:
            changelog = Path(temporary) / 'CHANGELOG.md'
            changelog.write_text(CHANGELOG, encoding='utf-8')
            output = Path(temporary) / 'CHANGELOG_v2.9.2.md'
            self.assertEqual(extract.main('v2.9.2', changelog, output), 0)
            self.assertIn('第二条', output.read_text(encoding='utf-8'))


if __name__ == '__main__':
    unittest.main()
