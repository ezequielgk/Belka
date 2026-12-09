"""Temporary Nix evaluator and a namespace for its logical store paths."""

import contextlib
import fcntl
import hashlib
import os
from pathlib import Path
import platform
import shutil
import ssl
import subprocess
import tarfile
import tempfile
import urllib.request


NIX_VERSION = "2.34.1"
NIX_SHA256 = "92fc64a0740353215dec590508b9008cc8bd8e7c3d2b387a65da28146a78442f"
NIX_URL = f"https://releases.nixos.org/nix/nix-{NIX_VERSION}/nix-{NIX_VERSION}-x86_64-linux.tar.xz"


def flag(name):
    return os.environ.get(name, "0").lower() in ("1", "true", "yes")


def fetch(url, destination):
    request = urllib.request.Request(url, headers={"User-Agent": "Belka-for-mymy/2.1.4"})
    with urlopen(request, timeout=60) as response, open(destination, "wb") as output:
        shutil.copyfileobj(response, output)


def urlopen(url, timeout=30):
    context = ssl.create_default_context(cafile="/etc/ssl/certs/ca-certificates.crt")
    return urllib.request.urlopen(url, timeout=timeout, context=context)


def digest_file(path):
    with open(path, "rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


@contextlib.contextmanager
def provider_lock(prefix):
    prefix.mkdir(parents=True, exist_ok=True)
    with open(prefix / ".nix-provider.lock", "a") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield


def bubblewrap(prefix):
    candidate = os.environ.get("BELKA_NIX_BWRAP")
    if not candidate:
        bundled = prefix / "libexec/bwrap"
        candidate = str(bundled) if bundled.is_file() else shutil.which("bwrap")
    if not candidate or not os.access(candidate, os.X_OK):
        raise RuntimeError("falta bwrap; ejecutá el instalador de este fork")
    return candidate


def namespace(prefix, store, readonly=True):
    command = [bubblewrap(prefix), "--die-with-parent"]
    # A fresh root lets an unprivileged user mount /nix without creating it on the host.
    for entry in sorted(Path("/").iterdir()):
        if entry.name in ("nix", "proc", "dev"):
            continue
        if entry.is_symlink():
            target = os.readlink(entry)
            if not target.startswith("/"):
                target = "/" + target
            command += ["--symlink", target, str(entry)]
        elif entry.is_dir() and os.access(entry, os.R_OK | os.X_OK):
            command += ["--bind", str(entry), str(entry)]
    command += ["--proc", "/proc", "--dev-bind", "/dev", "/dev", "--dir", "/nix"]
    command += ["--ro-bind" if readonly else "--bind", str(store), "/nix/store"]
    return command


class Engine:
    def __init__(self, prefix, cache, temporary):
        self.prefix = prefix
        self.cache = cache
        self.temporary = temporary

    def __enter__(self):
        if platform.machine() != "x86_64":
            raise RuntimeError("el evaluador temporal está verificado solo en x86_64-linux")
        self.temporary.mkdir(parents=True, exist_ok=True)
        self.prefix.mkdir(parents=True, exist_ok=True)
        self.evaluation_root = self.prefix / "nix-evaluation"
        self.nix_state = self.prefix / "nix-state"
        self.nix_cache = self.cache / "nix/cache"
        self.evaluation_root.mkdir(parents=True, exist_ok=True)
        self.nix_state.mkdir(parents=True, exist_ok=True)
        self.nix_cache.mkdir(parents=True, exist_ok=True)
        self.session = tempfile.TemporaryDirectory(prefix="nix-engine-", dir=self.temporary)
        self.root = Path(self.session.name)
        try:
            archive = self.bootstrap_archive()
            with tarfile.open(archive) as source:
                # The pinned official distribution needs its absolute /nix/store symlinks.
                source.extractall(self.root, filter="fully_trusted")
            distribution = self.root / f"nix-{NIX_VERSION}-x86_64-linux"
            self.store = distribution / "store"
            candidates = list(self.store.glob(f"*-nix-{NIX_VERSION}/bin/nix"))
            if len(candidates) != 1:
                raise RuntimeError("distribución temporal Nix incompleta")
            self.binary = "/nix/store/" + str(candidates[0].relative_to(self.store))
            self.environment = dict(os.environ)
            for key in tuple(self.environment):
                if key.startswith("NIX_") or key in ("LD_LIBRARY_PATH", "LD_PRELOAD", "LD_AUDIT"):
                    self.environment.pop(key)
            self.environment.update({
                "NIX_CONF_DIR": str(self.root / "conf"),
                "NIX_USER_CONF_FILES": "",
                "NIX_STATE_DIR": str(self.nix_state),
                "NIX_SSL_CERT_FILE": "/etc/ssl/certs/ca-certificates.crt",
                "XDG_CACHE_HOME": str(self.nix_cache),
                "XDG_CONFIG_HOME": str(self.root / "config"),
                "XDG_STATE_HOME": str(self.root / "state-home"),
                "LC_ALL": "C.UTF-8",
            })
            return self
        except BaseException:
            self.session.cleanup()
            raise

    def __exit__(self, *exception):
        self.session.cleanup()

    def bootstrap_archive(self):
        directory = self.cache / "nix/engine"
        directory.mkdir(parents=True, exist_ok=True)
        archive = directory / f"nix-{NIX_VERSION}-x86_64-linux.tar.xz"
        if archive.is_file() and digest_file(archive) == NIX_SHA256:
            return archive
        if flag("BELKA_OFFLINE"):
            raise RuntimeError("offline: falta el archivo verificado del evaluador temporal")
        incoming = archive.with_suffix(f".part.{os.getpid()}")
        try:
            print("belka: descargando evaluador temporal Nix (sin instalarlo)", file=__import__("sys").stderr)
            fetch(NIX_URL, incoming)
            if digest_file(incoming) != NIX_SHA256:
                raise RuntimeError("SHA256 inválido del evaluador temporal")
            os.replace(incoming, archive)
        finally:
            incoming.unlink(missing_ok=True)
        return archive

    def run(self, *arguments, store=None, program="nix", input_text=None):
        binary = str(Path(self.binary).with_name(program))
        command = namespace(self.prefix, self.store, readonly=False) + [binary]
        command += ["--store", str(store or self.evaluation_root)]
        command += ["--extra-experimental-features", "nix-command flakes"]
        command += ["--option", "build-users-group", "", "--option", "builders", ""]
        command += ["--option", "allow-import-from-derivation", "false"]
        command += ["--option", "substituters", "https://cache.nixos.org"]
        command += ["--option", "accept-flake-config", "false"]
        command += ["--option", "connect-timeout", "15", "--option", "download-attempts", "2"]
        command += list(arguments)
        result = subprocess.run(command, env=self.environment, input=input_text, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=600)
        if result.returncode:
            raise RuntimeError(result.stderr.strip() or f"{program} terminó con código {result.returncode}")
        if result.stderr:
            print(result.stderr.rstrip(), file=__import__("sys").stderr)
        return result.stdout
