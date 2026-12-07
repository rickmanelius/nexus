"""Model integrity checks: models.json matches nexus.yaml and _check verifies sha256."""
import hashlib
import os
import re
import tempfile
import unittest

from helpers import UNIT

import models  # noqa: E402


def _manifest_models(path):
    """Parse id, sha256 and size_bytes for each entry under models: in nexus.yaml."""
    with open(path, encoding="utf-8") as f:
        text = f.read()
    block = text.split("\nmodels:\n", 1)[1].split("\nentrypoint:\n", 1)[0]
    entries = {}
    cur = None
    for line in block.splitlines():
        m = re.match(r"^\s*-\s+id:\s*(\S+)", line)
        if m:
            cur = m.group(1)
            entries[cur] = {"id": cur}
            continue
        if cur is None:
            continue
        kv = re.match(r"^\s+(sha256|size_bytes):\s*(\S+)", line)
        if kv:
            k, v = kv.group(1), kv.group(2)
            entries[cur][k] = int(v) if k == "size_bytes" else v
    return entries


class ModelPinTest(unittest.TestCase):
    def test_models_json_matches_nexus_yaml(self):
        pins = models.load_pins(UNIT)
        declared = _manifest_models(os.path.join(UNIT, "nexus.yaml"))
        self.assertEqual(sorted(declared), ["classifier", "llm"])
        for mid, want in declared.items():
            self.assertEqual(pins[mid]["id"], want["id"])
            self.assertEqual(pins[mid]["sha256"], want["sha256"])
            self.assertEqual(pins[mid]["size_bytes"], want["size_bytes"])

    def test_check_accepts_exact_size_and_sha256(self):
        payload = b"fictitious-model-bytes"
        pin = {"size_bytes": len(payload), "sha256": hashlib.sha256(payload).hexdigest()}
        with tempfile.TemporaryDirectory() as tmp:
            p = os.path.join(tmp, pin["sha256"])
            with open(p, "wb") as f:
                f.write(payload)
            self.assertEqual(models._check(p, pin, "LLM"), p)

    def test_check_rejects_wrong_size(self):
        payload = b"fictitious-model-bytes"
        pin = {"size_bytes": len(payload) + 1, "sha256": hashlib.sha256(payload).hexdigest()}
        with tempfile.TemporaryDirectory() as tmp:
            p = os.path.join(tmp, pin["sha256"])
            with open(p, "wb") as f:
                f.write(payload)
            with self.assertRaises(models.ModelError) as ctx:
                models._check(p, pin, "LLM")
            self.assertIn("incomplete or wrong", str(ctx.exception))

    def test_check_rejects_sha256_mismatch_with_matching_size(self):
        payload = b"fictitious-model-bytes"
        tampered = b"Xictitious-model-bytes"
        self.assertEqual(len(payload), len(tampered))
        pin = {"size_bytes": len(payload), "sha256": hashlib.sha256(payload).hexdigest()}
        with tempfile.TemporaryDirectory() as tmp:
            p = os.path.join(tmp, pin["sha256"])
            with open(p, "wb") as f:
                f.write(tampered)
            with self.assertRaises(models.ModelError) as ctx:
                models._check(p, pin, "classifier")
            self.assertIn("sha256 mismatch", str(ctx.exception))

    def test_classifier_resolved_beside_sealed_llm_blob(self):
        llm_bytes = b"fake-llm-weights"
        clf_bytes = b"fake-classifier-weights"
        pins = {
            "llm": {"size_bytes": len(llm_bytes), "sha256": hashlib.sha256(llm_bytes).hexdigest()},
            "classifier": {"size_bytes": len(clf_bytes), "sha256": hashlib.sha256(clf_bytes).hexdigest()},
        }
        with tempfile.TemporaryDirectory() as tmp:
            llm_p = os.path.join(tmp, pins["llm"]["sha256"])
            clf_p = os.path.join(tmp, pins["classifier"]["sha256"])
            with open(llm_p, "wb") as f:
                f.write(llm_bytes)
            with open(clf_p, "wb") as f:
                f.write(clf_bytes)
            env = {"NEXUS_MODEL_PATH": llm_p}
            self.assertEqual(models.llm_path(pins, env=env), llm_p)
            self.assertEqual(models.classifier_path(pins, env=env, home=tmp), clf_p)


if __name__ == "__main__":
    unittest.main()
