"""The entity redaction guide: every profile in docs/entities.md loads and matches its example output."""
import json
import os
import re
import unittest

from helpers import DOCS, RELEASE, config

import pipeline  # noqa: E402
import spans  # noqa: E402


def _extract_examples(doc):
    """Return [(profile_dict, sample_input, expected_body)] for every numbered example in docs/entities.md."""
    sections = re.split(r"^## \d+\.", doc, flags=re.M)[1:]
    out = []
    for sec in sections:
        prof_m = re.search(r"```json\n(.*?)\n```", sec, re.S)
        sample_m = re.search(r"Sample input:\n\n```text\n(.*?)\n```", sec, re.S)
        output_m = re.search(r"Output:\n\n```text\n(.*?)\n```", sec, re.S)
        if prof_m and sample_m and output_m:
            prof = json.loads(prof_m.group(1))
            report_text = output_m.group(1)
            # Strip header line and summary table to get the cleaned document body.
            body = report_text.split("\n\n", 1)[1].split("\n\n## PII replaced", 1)[0]
            out.append((prof, sample_m.group(1), body))
    return out


class EntitiesDocTest(unittest.TestCase):
    def setUp(self):
        with open(os.path.join(DOCS, "entities.md"), encoding="utf-8") as f:
            self.doc = f.read()

    def test_readme_links_to_entities_guide(self):
        with open(os.path.join(RELEASE, "README.md"), encoding="utf-8") as f:
            readme = f.read()
        self.assertIn("docs/entities.md", readme)

    def test_every_json_profile_in_doc_loads(self):
        blocks = re.findall(r"```json\n(.*?)\n```", self.doc, re.S)
        self.assertGreaterEqual(len(blocks), 5)
        for raw in blocks:
            data = json.loads(raw)
            cfg = config(data, name=data["name"])
            self.assertEqual(cfg.name, data["name"])

    def test_every_example_profile_matches_its_documented_output(self):
        examples = _extract_examples(self.doc)
        self.assertEqual(len(examples), 5)
        for prof, sample, expected_body in examples:
            with self.subTest(profile=prof["name"]):
                cfg = config(prof, name=prof["name"])
                pipe = pipeline.Pipeline(cfg, layers=("rules",))
                text = pipeline.normalize_text(sample)
                assigned = pipe.run(text)
                actual_body = spans.render(text, assigned).rstrip("\n")
                self.assertEqual(actual_body, expected_body)

    def test_rules_layer_probe_limits(self):
        org_cfg = config(
            {"name": "probe-org", "base": "strict",
             "deny": [{"class": "ORGANIZATION", "term": "Acme Widgets"}]},
            name="probe-org",
        )
        proj_cfg = config(
            {"name": "probe-proj", "base": "strict",
             "classes": [{"id": "PROJECT", "tag": "PROJECT", "tier": "A", "name": "Project", "match": "casefold"}],
             "deny": [{"class": "PROJECT", "term": "Bluebird"}]},
            name="probe-proj",
        )

        def run(cfg, text):
            pipe = pipeline.Pipeline(cfg, layers=("rules",))
            return spans.render(text, pipe.run(text))

        self.assertEqual(run(org_cfg, "Signed with Acme Widgets today."), "Signed with [ORG_1] today.")
        self.assertEqual(run(org_cfg, "Signed with ACME WIDGETS today."), "Signed with ACME WIDGETS today.")
        self.assertEqual(run(org_cfg, "Acme agreed"), "Acme agreed")
        self.assertEqual(run(org_cfg, "Acme Widgets, Inc. agreed"), "[ORG_1], Inc. agreed")
        self.assertEqual(run(org_cfg, "visit acmewidgets.com"), "visit acmewidgets.com")
        self.assertEqual(run(proj_cfg, "project BLUEBIRD ships"), "project [PROJECT_1] ships")


if __name__ == "__main__":
    unittest.main()
