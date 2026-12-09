import base64
import gzip
import io
import json
import os
from pathlib import Path
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch, MagicMock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "libexec"))
import belka_nix as provider


def package(prefix="/tmp/example prefix"):
    return {"format": 1, "name": "hello", "exec": "hello", "source": "nix:hello",
            "version": "1.0+abcdef", "prefix": prefix, "native": False,
            "outputs": ["/nix/store/" + "a" * 32 + "-hello-1.0"]}


class ProviderTests(unittest.TestCase):
    def test_source_urls_and_name(self):
        self.assertEqual(provider.source_name("nix:hello"), "hello")
        self.assertEqual(provider.source_name("flake:https://github.com/owner/repo#packages.x86_64-linux.tool"), "tool")
        self.assertEqual(provider.source_parts("nix:hello"), (None, "hello"))
        self.assertEqual(provider.source_parts("flake:https://github.com/owner/repo#tool"), ("github:owner/repo", "tool"))
        for source in ("nix:../../etc/passwd", "flake:https://host/repo#x\nboom", "nix:hello#evil"):
            with self.assertRaises(ValueError):
                provider.source_parts(source)

    def test_tokens_reject_paths_and_shell_commands(self):
        for field, value in (("outputs", ["/nix/store/" + "a" * 32 + "-hello/../../etc"]),
                             ("exec", "hello; touch bad"), ("name", "../bad"),
                             ("prefix", "relative"), ("format", 5)):
            data = package()
            data[field] = value
            with self.assertRaises(ValueError):
                provider.decode(provider.encode(data))

    def test_adapter_is_repeatable_and_contains_no_library_copies(self):
        data = package("/tmp/prefix 'with quotes")
        first = provider.adapter(data)
        self.assertEqual(first, provider.adapter(data))
        with tarfile.open(fileobj=io.BytesIO(first), mode="r:gz") as archive:
            self.assertEqual(archive.getnames(), [".belka-nix.json", "bin/hello"])
            self.assertEqual(json.load(archive.extractfile(".belka-nix.json")), data)
            launcher = archive.extractfile("bin/hello").read().decode()
            self.assertIn('"$@"', launcher)
            self.assertIn("exec python3 ", launcher)
            self.assertIn("run --prefix", launcher)
            self.assertEqual(archive.getmember("bin/hello").mode, 0o755)

    def test_retains_current_previous_and_generation_packages(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            root = Path(temporary)
            with patch.dict(os.environ, {"BELKA_PREFIX": str(root / "prefix"),
                                         "BELKA_STATE_DIR": str(root / "state")}):
                client = provider.Provider()
                current = package(str(client.prefix))
                previous = dict(current, version="0.9+abcdef")
                declared = dict(current, name="other", version="3.0+abcdef")
                manifest = client.state / "hello/manifest"
                manifest.parent.mkdir(parents=True)
                manifest.write_text("url=" + provider.encode(current) + "\n")
                manifest.with_name("manifest.bak").write_text("url=" + provider.encode(previous) + "\n")
                generation = client.prefix / "generations/2/meta/packages.tsv"
                generation.parent.mkdir(parents=True)
                generation.write_text("other\t3.0+abcdef\tsha\t" + provider.encode(declared) + "\n")
                self.assertEqual({(item["name"], item["version"]) for item in client.retained()},
                                 {("hello", "1.0+abcdef"), ("hello", "0.9+abcdef"), ("other", "3.0+abcdef")})

    def test_failed_copy_never_publishes_adapter(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            root = Path(temporary)
            with patch.dict(os.environ, {"BELKA_PREFIX": str(root / "prefix")}):
                client = provider.Provider()
                engine = MagicMock()
                engine.run.side_effect = RuntimeError("signature rejected")
                manager = MagicMock()
                manager.__enter__.return_value = engine
                destination = root / "bundle.tar.gz"
                with patch.object(client, "engine", return_value=manager):
                    with self.assertRaisesRegex(RuntimeError, "signature"):
                        client.materialize(package(str(client.prefix)), destination)
                self.assertFalse(destination.exists())
                self.assertFalse((client.runtime / "nix/var/nix/gcroots/belka").exists())


if __name__ == "__main__":
    unittest.main()
