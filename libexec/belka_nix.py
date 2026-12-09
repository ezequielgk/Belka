#!/usr/bin/env python3
"""Nixpkgs binary sources for Belka, with a temporary evaluator."""

import argparse
import base64
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tarfile
import urllib.request

from belka_nix_engine import Engine, flag, namespace, provider_lock, urlopen


SCHEME = "nix+json:"
SUFFIX = "/bundle.tar.gz"
STORE_PATH = re.compile(r"/nix/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+\Z")
NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._+-]*\Z")
ATTRIBUTE = re.compile(r"[A-Za-z0-9_+.-]+\Z")


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode()


def valid_name(value):
    return isinstance(value, str) and NAME.fullmatch(value) and ".." not in value


def decode(token):
    if not token.startswith(SCHEME) or not token.endswith(SUFFIX) or len(token) > 131072:
        raise ValueError("token de paquete Nix inválido")
    payload = token[len(SCHEME):-len(SUFFIX)]
    data = json.loads(base64.b64decode(payload + "=" * (-len(payload) % 4), altchars=b"-_", validate=True))
    if data.get("format") != 1 or not valid_name(data.get("name")) or not valid_name(data.get("exec")):
        raise ValueError("nombre o ejecutable inválido en token Nix")
    outputs = data.get("outputs")
    if not isinstance(outputs, list) or not outputs or not all(isinstance(p, str) and STORE_PATH.fullmatch(p) for p in outputs):
        raise ValueError("outputs inválidos en token Nix")
    if data.get("prefix") != str(Path(data.get("prefix", "")).absolute()):
        raise ValueError("prefijo no absoluto en token Nix")
    if not isinstance(data.get("source"), str) or not valid_name(data.get("version")):
        raise ValueError("metadatos inválidos en token Nix")
    return data


def encode(data):
    return SCHEME + base64.urlsafe_b64encode(canonical(data)).decode().rstrip("=") + SUFFIX


def source_parts(source):
    value = source.removeprefix("nix:")
    if value.startswith("flake:"):
        value = value[6:]
    if source.startswith("nix:") and ":" not in value and "/" not in value:
        if not ATTRIBUTE.fullmatch(value) or "#" in value:
            raise ValueError("atributo nix: inválido")
        return None, value
    reference, separator, attribute = value.partition("#")
    if reference.startswith("https://github.com/"):
        reference = "github:" + reference[len("https://github.com/"):].removesuffix(".git").rstrip("/")
    if not reference.startswith(("github:", "git+https:", "https:", "path:", "/", "./")):
        raise ValueError("usá nix:paquete o flake:URL#paquete")
    if separator and (not attribute or not ATTRIBUTE.fullmatch(attribute)):
        raise ValueError("selector de flake inválido")
    return reference, attribute or "default"


def source_name(source):
    reference, attribute = source_parts(source)
    name = attribute.rsplit(".", 1)[-1]
    if name == "default" and reference:
        name = reference.split("?", 1)[0].rstrip("/").rsplit("/", 1)[-1]
    if not valid_name(name):
        raise ValueError("no se pudo derivar un nombre de paquete")
    return name


def adapter(data):
    helper = str(Path(data["prefix"]) / "libexec/belka_nix.py")
    target = data["outputs"][0] + "/bin/" + data["exec"]
    wrapper = "#!/bin/sh\nexec python3 " + shlex.join([helper, "run", "--prefix", data["prefix"], target]) + ' "$@"\n'
    buffer = io.BytesIO()
    with gzip.GzipFile(fileobj=buffer, mode="wb", filename="", mtime=0) as compressed:
        with tarfile.open(fileobj=compressed, mode="w", format=tarfile.USTAR_FORMAT) as archive:
            for name, content, mode in ((".belka-nix.json", canonical(data), 0o644),
                                        ("bin/" + data["exec"], wrapper.encode(), 0o755)):
                entry = tarfile.TarInfo(name)
                entry.size = len(content)
                entry.mode = mode
                archive.addfile(entry, io.BytesIO(content))
    return buffer.getvalue()


def atomic_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    incoming = path.with_name(path.name + f".tmp.{os.getpid()}")
    try:
        incoming.write_bytes(canonical(data))
        os.replace(incoming, path)
    finally:
        incoming.unlink(missing_ok=True)


class Provider:
    def __init__(self):
        self.prefix = Path(os.environ.get("BELKA_PREFIX") or Path.home() / ".local/belka").absolute()
        self.state = Path(os.environ.get("BELKA_STATE_DIR") or Path.home() / ".local/share/belka").absolute()
        self.cache = Path(os.environ.get("BELKA_CACHE_DIR") or Path.home() / ".cache/belka").absolute()
        self.temporary = Path(os.environ.get("BELKA_TMPDIR") or os.environ.get("TMPDIR", "/tmp")).absolute()
        self.runtime = self.prefix / "nix-root"

    def engine(self):
        return Engine(self.prefix, self.cache, self.temporary)

    def resolve(self, source, name, executable=None, native=False):
        if not valid_name(name) or (executable and not valid_name(executable)):
            raise ValueError("nombre de paquete o ejecutable inválido")
        key = hashlib.sha256(canonical([source, name, executable, str(self.prefix), native])).hexdigest()
        saved = self.cache / "nix/resolutions" / (key + ".json")
        if saved.exists() and not flag("BELKA_NIX_REFRESH"):
            data = json.loads(saved.read_text())
            decode(encode(data))
            return data
        if flag("BELKA_OFFLINE"):
            raise RuntimeError("offline: no hay resolución fijada para " + source)
        reference, attribute = source_parts(source)
        with self.engine() as engine:
            if reference is None:
                with urlopen("https://channels.nixos.org/nixos-unstable/git-revision", timeout=30) as response:
                    revision = response.read(128).decode().strip()
                if not re.fullmatch(r"[0-9a-f]{40}", revision):
                    raise ValueError("revisión inválida del canal nixos-unstable")
                reference = "github:NixOS/nixpkgs/" + revision
                attribute = "legacyPackages.x86_64-linux." + attribute
                locked_reference = reference
            else:
                print(f"belka: fijando el flake {reference}; puede tardar la primera vez", file=sys.stderr)
                metadata = json.loads(engine.run("flake", "metadata", "--json", "--no-write-lock-file", reference))
                locked_reference = metadata["url"]
            installable = locked_reference + "#" + attribute
            expression = '''p: {
              version = p.version or "unknown";
              name = p.pname or p.name;
              main = p.meta.mainProgram or (p.pname or p.name);
              outputs = map (o: p.${o}.outPath)
                (builtins.filter (o: !(builtins.elem o ["man" "doc" "dev" "debug"]))
                  (p.meta.outputsToInstall or [p.outputName or "out"]));
            }'''
            native_expression = None
            cpu = None
            if native:
                if not source.startswith("nix:") or source_parts(source)[0] is not None:
                    raise ValueError("--native admite por ahora atributos nix:paquete de Nixpkgs")
                cpu = native_cpu()
                short_attribute = source_parts(source)[1]
                native_expression = '''let
                  pkgs = (builtins.getFlake %s).legacyPackages.x86_64-linux;
                  p = pkgs.lib.attrByPath %s (throw "atributo ausente") pkgs;
                in p.override { stdenv = pkgs.stdenvAdapters.withCFlags
                  [ %s %s ] pkgs.stdenv; }''' % (
                    json.dumps(locked_reference),
                    "[ " + " ".join(json.dumps(part) for part in short_attribute.split(".")) + " ]",
                    json.dumps("-march=" + cpu), json.dumps("-mtune=" + cpu))
                result = json.loads(engine.run("eval", "--json", "--expr", native_expression, "--apply", expression))
                if result["outputs"] == json.loads(engine.run("eval", "--json", installable,
                        "--no-write-lock-file", "--apply", expression))["outputs"]:
                    raise ValueError("la receta ignora el cambio de stdenv; no se puede afirmar una optimización nativa")
                print(f"belka: compilando {name} para {cpu}; dependencias compatibles desde caché", file=sys.stderr)
                engine.run("build", "--no-link", "--print-build-logs", "--expr", native_expression,
                           "--option", "cores", "2")
                self.runtime.mkdir(parents=True, exist_ok=True)
                with provider_lock(self.prefix):
                    engine.run("copy", "--from", str(engine.evaluation_root),
                               *result["outputs"], store=self.runtime)
            else:
                result = json.loads(engine.run("eval", "--json", "--no-write-lock-file", installable, "--apply", expression))
        outputs = result["outputs"]
        identity = hashlib.sha256(canonical(outputs)).hexdigest()[:12]
        version = re.sub(r"[^A-Za-z0-9._+-]", "-", result["version"]) + "+" + identity
        data = {"format": 1, "name": name, "source": source, "locked": locked_reference,
                "attribute": attribute, "outputs": outputs, "exec": executable or result["main"],
                "version": version, "prefix": str(self.prefix), "native": native, "cpu": cpu}
        decode(encode(data))
        atomic_json(saved, data)
        return data

    def root_directory(self, data):
        identity = hashlib.sha256(canonical(data)).hexdigest()
        return self.runtime / "nix/var/nix/gcroots/belka" / identity

    def materialize(self, data, destination):
        if data["prefix"] != str(self.prefix):
            raise ValueError("el paquete fue resuelto para otro prefijo de Belka")
        self.runtime.mkdir(parents=True, exist_ok=True)
        with provider_lock(self.prefix), self.engine() as engine:
            if flag("BELKA_OFFLINE") or data["native"]:
                engine.run("path-info", "--recursive", *data["outputs"], store=self.runtime)
            else:
                engine.run("copy", "--from", "https://cache.nixos.org", *data["outputs"], store=self.runtime)
            target = self.runtime / data["outputs"][0].lstrip("/") / "bin" / data["exec"]
            if not target.exists():
                raise RuntimeError("el paquete no contiene bin/" + data["exec"] + "; usá -e para elegir el ejecutable")
            roots = self.root_directory(data)
            roots.mkdir(parents=True, exist_ok=True)
            for index, output in enumerate(data["outputs"]):
                engine.run("--realise", output, "--add-root", str(roots / str(index)),
                           store=self.runtime, program="nix-store")
            content = adapter(data)
            incoming = destination.with_name(destination.name + f".tmp.{os.getpid()}")
            try:
                destination.parent.mkdir(parents=True, exist_ok=True)
                incoming.write_bytes(content)
                os.replace(incoming, destination)
            finally:
                incoming.unlink(missing_ok=True)

    def retained(self):
        data = {}
        for manifest in self.state.glob("*/manifest*"):
            if manifest.name not in ("manifest", "manifest.bak"):
                continue
            for line in manifest.read_text().splitlines():
                if line.startswith("url=" + SCHEME):
                    item = decode(line[4:])
                    data[encode(item)] = item
        for metadata in (self.prefix / "generations").glob("[0-9]*/meta/packages.tsv"):
            for row in metadata.read_text().splitlines():
                columns = row.split("\t")
                if len(columns) == 4 and columns[3].startswith(SCHEME):
                    item = decode(columns[3])
                    data[encode(item)] = item
        return list(data.values())

    def gc(self):
        if not (self.runtime / "nix/var/nix/db/db.sqlite").exists():
            return
        with provider_lock(self.prefix):
            retained = self.retained()
            keep = {self.root_directory(data).name for data in retained}
            roots = self.runtime / "nix/var/nix/gcroots/belka"
            obsolete = []
            for root in roots.iterdir() if roots.exists() else []:
                if root.is_dir() and not root.is_symlink() and root.name not in keep:
                    obsolete.append(root)
            if not obsolete:
                return
            for root in obsolete:
                    shutil.rmtree(root)
            with self.engine() as engine:
                engine.run("store", "gc", "--option", "keep-derivations", "false",
                           "--option", "keep-outputs", "false", store=self.runtime)
            retained_versions = {(data["name"], data["version"]) for data in retained}
            for metadata in (self.prefix / "store").glob("*/*/tree/.belka-nix.json"):
                version_directory = metadata.parent.parent
                key = (version_directory.parent.name, version_directory.name)
                if key not in retained_versions and not version_directory.is_symlink():
                    shutil.rmtree(version_directory)

    def run(self, target, arguments):
        parts = target.split("/")
        root = "/".join(parts[:4])
        if not STORE_PATH.fullmatch(root) or ".." in parts or not target.startswith(root + "/bin/"):
            raise ValueError("ejecutable fuera del store administrado")
        physical = self.runtime / target.lstrip("/")
        if not physical.exists():
            raise RuntimeError("no existe el ejecutable administrado: " + target)
        command = namespace(self.prefix, self.runtime / "nix/store") + [target] + arguments
        os.execv(command[0], command)


def native_cpu():
    result = subprocess.run(["gcc", "-march=native", "-Q", "--help=target"], text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
    match = re.search(r"-march=\s+([A-Za-z0-9_-]+)", result.stdout)
    if not match or match[1] == "native":
        raise RuntimeError("no se pudo identificar una CPU explícita con gcc")
    return match[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    name = commands.add_parser("name")
    name.add_argument("source")
    resolve = commands.add_parser("resolve")
    resolve.add_argument("source")
    resolve.add_argument("name")
    resolve.add_argument("--native", action="store_true")
    resolve.add_argument("--bin")
    archive = commands.add_parser("archive")
    archive.add_argument("token")
    archive.add_argument("destination", type=Path)
    source = commands.add_parser("source")
    source.add_argument("token")
    commands.add_parser("gc")
    run = commands.add_parser("run")
    run.add_argument("--prefix", required=True)
    run.add_argument("target")
    run.add_argument("arguments", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if args.command == "name":
        print(source_name(args.source))
        return
    if args.command == "source":
        print(decode(args.token)["source"])
        return
    if args.command == "run":
        os.environ["BELKA_PREFIX"] = args.prefix
    provider = Provider()
    if args.command == "resolve":
        data = provider.resolve(args.source, args.name, getattr(args, "bin"), args.native)
        print("\t".join((data["version"], encode(data), hashlib.sha256(adapter(data)).hexdigest(), data["exec"])))
    elif args.command == "archive":
        provider.materialize(decode(args.token), args.destination)
    elif args.command == "gc":
        provider.gc()
    elif args.command == "run":
        provider.run(args.target, args.arguments)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, RuntimeError, OSError, KeyError, json.JSONDecodeError, subprocess.SubprocessError) as error:
        print("belka-nix: " + str(error), file=sys.stderr)
        sys.exit(1)
