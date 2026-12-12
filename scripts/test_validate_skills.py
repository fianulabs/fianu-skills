"""Run: python3 -m unittest scripts/test_validate_skills.py

Regression coverage for [004]: validate-skills.sh's facts-region strip must
not be greedy across two regions on one line, and an unclosed opening marker
must not hide every canary after it.
"""
import os
import pathlib
import subprocess
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).with_name("validate-skills.sh")
SKILL = "---\nname: {name}\ndescription: d\n---\n{body}\n"


def tree(files):
    root = pathlib.Path(tempfile.mkdtemp())
    for rel, text in files.items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
    return root


def run_validate(root, env=None):
    dest = root / "scripts" / "validate-skills.sh"
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(SCRIPT.read_text(encoding="utf-8"), encoding="utf-8")
    dest.chmod(0o755)
    return subprocess.run(["sh", str(dest)], cwd=root, capture_output=True, text=True,
                          env={**os.environ, **(env or {})})


class ValidateSkillsTest(unittest.TestCase):
    def test_a_canary_between_two_same_line_regions_is_still_detected(self):
        root = tree({
            "skills/a/SKILL.md": SKILL.format(name="a", body="record_violation"),
            "skills/b/SKILL.md": SKILL.format(name="b", body=(
                "<!-- facts:measure-types -->x<!-- /facts:measure-types --> "
                "record_violation "
                "<!-- facts:result-keys -->y<!-- /facts:result-keys -->")),
        })
        result = run_validate(root)
        out = result.stdout + result.stderr
        self.assertNotEqual(result.returncode, 0, out)
        self.assertIn("skills/b/SKILL.md", out)

    def test_an_unclosed_marker_does_not_hide_a_later_canary(self):
        root = tree({
            "skills/a/SKILL.md": SKILL.format(name="a", body="record_violation"),
            "skills/b/SKILL.md": SKILL.format(name="b", body=(
                "<!-- facts:measure-types -->x and no close\n"
                "record_violation\n")),
        })
        result = run_validate(root)
        out = result.stdout + result.stderr
        self.assertNotEqual(result.returncode, 0, out)
        self.assertIn("skills/b/SKILL.md", out)


def skill_of(lines, name="a", description="d"):
    """A SKILL.md of exactly `lines` newline-terminated lines."""
    head = f"---\nname: {name}\ndescription: {description}\n---\n"
    return head + "x\n" * (lines - 4)


class SizeLimitTest(unittest.TestCase):
    def test_501_lines_fails_and_names_the_file(self):
        result = run_validate(tree({"skills/a/SKILL.md": skill_of(501)}))
        out = result.stdout + result.stderr
        self.assertNotEqual(result.returncode, 0, out)
        self.assertIn("skills/a/SKILL.md", out)
        self.assertIn("501 lines", out)

    def test_500_lines_passes(self):
        result = run_validate(tree({"skills/a/SKILL.md": skill_of(500)}))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_a_1025_character_description_fails(self):
        result = run_validate(tree({"skills/a/SKILL.md": skill_of(10, description="d" * 1025)}))
        out = result.stdout + result.stderr
        self.assertNotEqual(result.returncode, 0, out)
        self.assertIn("1025 characters", out)

    def test_a_1024_character_description_passes(self):
        result = run_validate(tree({"skills/a/SKILL.md": skill_of(10, description="d" * 1024)}))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_501_lines_without_a_trailing_newline_fails(self):
        result = run_validate(tree({"skills/a/SKILL.md": skill_of(501).rstrip("\n")}))
        out = result.stdout + result.stderr
        self.assertNotEqual(result.returncode, 0, out)
        self.assertIn("501 lines", out)

    def test_a_description_is_counted_in_characters_in_any_locale(self):
        text = skill_of(10, description="\u2014" + "d" * 1023)  # 1024 characters, 1026 bytes
        for locale in ("C", "en_US.UTF-8"):
            result = run_validate(tree({"skills/a/SKILL.md": text}), env={"LC_ALL": locale})
            self.assertEqual(result.returncode, 0, locale + result.stdout + result.stderr)

    def test_a_description_spread_over_lines_fails(self):
        for value in (">-\n  " + "d" * 2000, '"first line\n  second line"'):
            result = run_validate(tree({"skills/a/SKILL.md": skill_of(10, description=value)}))
            out = result.stdout + result.stderr
            self.assertNotEqual(result.returncode, 0, out)
            self.assertIn("one line", out)

    def test_emphasis_words_outside_code_fences_warn_and_still_pass(self):
        body = "You MUST do this.\nNEVER skip that. ALWAYS check.\nMUSTARD is fine.\n```\nIMPORTANT in code\n```\n"
        result = run_validate(tree({"skills/a/SKILL.md": SKILL.format(name="a", body=body)}))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("skills/a/SKILL.md: 2 lines", result.stderr)


class BoundedReadsTest(unittest.TestCase):
    """Check 7: no skill pages an inventory route (assets, notes, releases) to the end."""

    def test_a_skill_that_paginates_an_inventory_route_fails_and_names_the_line(self):
        for call in ("fianu api assets --paginate",
                     "fianu api /api/notes --paginate --jq '.[].uuid'",
                     "fianu api evidence/notes?limit=100 --paginate",
                     "fianu api releases --paginate",
                     "fianu api assets/summaries -f limit=500 --paginate"):
            body = "List them:\n\n```bash\n" + call + "\n```\n"
            result = run_validate(tree({"skills/a/SKILL.md": SKILL.format(name="a", body=body)}))
            out = result.stdout + result.stderr
            self.assertNotEqual(result.returncode, 0, call + out)
            self.assertIn("skills/a/SKILL.md:8", out, call)
            self.assertIn("inventory route", out, call)

    def test_a_reference_file_is_checked_too(self):
        result = run_validate(tree({
            "skills/a/SKILL.md": SKILL.format(name="a", body="See references/reads.md."),
            "skills/a/references/reads.md": "# Reads\n\nfianu api assets --paginate\n",
        }))
        out = result.stdout + result.stderr
        self.assertNotEqual(result.returncode, 0, out)
        self.assertIn("skills/a/references/reads.md:3", out)

    def test_a_work_queue_and_a_bounded_asset_read_pass(self):
        body = ("fianu api tickets --paginate\n"
                "fianu api assets -X GET -f limit=50\n"
                "fianu api assets/abc-123/gates --paginate\n"
                "Never add --paginate to a call on an inventory route: assets, notes, releases.\n")
        result = run_validate(tree({"skills/a/SKILL.md": SKILL.format(name="a", body=body)}))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_a_bounded_read_with_a_note_about_paginate_on_its_line_passes(self):
        body = ("`fianu api assets -X GET -f limit=50` reads one page: never add `--paginate` to it.\n"
                "fianu api notes -X GET -f limit=20 | jq length  # no --paginate\n"
                "| `fianu api assets -X GET -f name=web` | one asset, never --paginate |\n"
                "fianu api releases -X GET -f limit=10; echo use --paginate on tickets only\n"
                "fianu api assets --jq '.[] | .name' -X GET -f limit=5 && echo never --paginate\n"
                "fianu api assets -X GET -f limit=5 & echo no --paginate\n")
        result = run_validate(tree({"skills/a/SKILL.md": SKILL.format(name="a", body=body)}))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_paginate_inside_the_command_still_fails_before_a_pipe_or_in_backticks(self):
        for line in ("fianu api assets -f limit=50 --paginate | jq .",
                     "fianu api 'assets?limit=50' --paginate",
                     'fianu api "/api/notes?limit=5&q=a" --paginate',
                     "fianu api 'assets' -X GET -f limit=5 --paginate",
                     "fianu api assets --jq '.[] | .name' --paginate",
                     'fianu api notes --jq ".[] | .uuid" --paginate',
                     "fianu api assets?assetType=repository&limit=100 --paginate",
                     "fianu api notes -f q=a#b --paginate",
                     "Do not run `fianu api notes --paginate` on a tenant.",
                     "| `fianu api releases --paginate` | every release |"):
            body = "Text:\n\n" + line + "\n"
            result = run_validate(tree({"skills/a/SKILL.md": SKILL.format(name="a", body=body)}))
            self.assertNotEqual(result.returncode, 0, line + result.stdout + result.stderr)

    def test_a_field_on_an_inventory_read_without_get_fails(self):
        # -f, -F or --input makes the CLI send a POST unless -X says otherwise:
        # POST /api/assets is the create route, not a page of assets.
        for call in ("fianu api assets -f limit=50",
                     "fianu api releases -F limit=10 --jq '.[].name'",
                     "fianu api notes --input q.json",
                     "fianu api 'assets?limit=5' -f name=web",
                     "`fianu api assets -f name=web` reads one asset."):
            body = "Read:\n\n" + call + "\n"
            result = run_validate(tree({"skills/a/SKILL.md": SKILL.format(name="a", body=body)}))
            out = result.stdout + result.stderr
            self.assertNotEqual(result.returncode, 0, call + out)
            self.assertIn("-X GET", out, call)

    def test_an_inventory_read_with_get_or_a_query_string_passes(self):
        body = ("fianu api assets -X GET -f limit=50\n"
                "fianu api releases --request GET -F limit=10\n"
                "fianu api assets?limit=50\n"
                "fianu api 'assets?limit=50' | jq length  # never --paginate\n"
                "fianu api 'assets?limit=5' -X GET -f name=web\n"
                "fianu api tickets -f status=open\n"
                "fianu api assets/abc-123/properties -f key=x\n"
                "fianu api assets -X get -f limit=5\n"
                "fianu api notes -X=GET -f limit=5\n"
                "fianu api assets -XGET -f limit=5\n"
                "fianu api releases --request=GET -f limit=5\n"
                "fianu api releases -X POST -F name=v2 -F version=2\n"
                "fianu api assets?limit=5 --jq '.[] | select(.name | test(\" -f \"))'\n")
        result = run_validate(tree({"skills/a/SKILL.md": SKILL.format(name="a", body=body)}))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_the_vendored_provider_docs_are_not_checked(self):
        result = run_validate(tree({
            "skills/a/SKILL.md": SKILL.format(name="a", body="x"),
            "skills/a/references/provider-docs/data.md": "fianu api assets --paginate\n",
        }))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
