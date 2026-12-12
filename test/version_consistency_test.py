import importlib.util
import tempfile
import unittest
from pathlib import Path


def load_script(name):
    path = Path(__file__).resolve().parents[1] / '.github' / 'scripts' / f'{name}.py'
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


versions = load_script('check_versions')

PUBSPEC = """name: iris
version: 2.9.2+59
msix_config:
  msix_version: 2.9.2.0
  display_name: IRIS
"""

INNO = '#define MyAppVersion "2.9.2"\n'
CHANGELOG = '# Changelog\n\n## 未发布\n\n## v2.9.2\n\n### 修复\n\n* 修好了\n'


class VersionConsistencyTest(unittest.TestCase):
    def test_consistent_sources_have_no_problems(self):
        self.assertEqual(versions.problems(PUBSPEC, INNO, CHANGELOG), [])

    def test_installer_version_must_match(self):
        problems = versions.problems(
            PUBSPEC, '#define MyAppVersion "2.9.1"\n', CHANGELOG)
        self.assertEqual(len(problems), 1)
        self.assertIn('inno.iss', problems[0])

    def test_msix_version_must_match(self):
        pubspec = PUBSPEC.replace('2.9.2.0', '2.9.1.0')
        problems = versions.problems(pubspec, INNO, CHANGELOG)
        self.assertEqual(len(problems), 1)
        self.assertIn('msix_config.msix_version', problems[0])

    def test_changelog_section_must_exist_and_be_non_empty(self):
        missing = versions.problems(PUBSPEC, INNO, '# Changelog\n')
        self.assertEqual(len(missing), 1)
        self.assertIn('missing `## v2.9.2`', missing[0])

        empty = versions.problems(PUBSPEC, INNO, '## v2.9.2\n\n## v2.9.1\n')
        self.assertEqual(len(empty), 1)
        self.assertIn('is empty', empty[0])

    def test_pubspec_without_version_is_reported(self):
        problems = versions.problems('name: iris\n', INNO, CHANGELOG)
        self.assertEqual(len(problems), 1)
        self.assertIn('version', problems[0])

    def test_build_number_is_ignored_and_prerelease_gets_four_parts(self):
        pubspec = PUBSPEC.replace('2.9.2+59', '2.9.2-beta.1+59').replace(
            '2.9.2.0', '2.9.2.0')
        self.assertEqual(
            versions.problems(
                pubspec,
                '#define MyAppVersion "2.9.2-beta.1"\n',
                '## v2.9.2-beta.1\n\n* 修好了\n',
            ),
            [])

    def test_main_reports_missing_files_on_disk(self):
        with tempfile.TemporaryDirectory() as temporary:
            with self.assertRaises(FileNotFoundError):
                versions.main(temporary)


if __name__ == '__main__':
    unittest.main()
