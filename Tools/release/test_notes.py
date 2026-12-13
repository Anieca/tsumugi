import re
import unittest

import bump


class ReleaseNotesTests(unittest.TestCase):
    def test_published_versions(self):
        page = bump.read("docs/releases.html")
        versions = re.findall(r"^## \[([0-9.]+)\]", bump.read("CHANGELOG.md"), re.M)
        self.assertTrue(versions)
        for version in versions:
            with self.subTest(version=version):
                body = bump.release_body(page, version)
                self.assertNotIn("### 判断", body)
                self.assertIn("TSUMUGI_REF=v" + version + " sh", bump.notes(version))

    def test_internal_summary(self):
        page = bump.read("docs/releases.html")
        summary = bump.release_body(page, "0.9.7")
        self.assertEqual(summary.count("。"), 1)
        self.assertNotIn("最新", summary)
        with self.assertRaises(SystemExit):
            bump.release_body(page.replace(summary, summary * 2), "0.9.7")

    def test_detailed_notes(self):
        body = bump.release_body(bump.read("docs/releases.html"), "0.9.0")
        self.assertIn("**新機能**", body)
        self.assertIn("main", body)
        self.assertNotIn("class=", body)

    def test_missing_or_duplicate_article(self):
        page = bump.read("docs/releases.html")
        for invalid in ("", page + page):
            with self.assertRaises(SystemExit):
                bump.release_body(invalid, "0.9.0")


if __name__ == "__main__":
    unittest.main()
