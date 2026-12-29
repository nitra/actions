#!/usr/bin/env python3
"""Bridge a verified Sampo executable between Cargo and a Forgejo cache."""

import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile

STAGE_NAME = ".sampo-macos-action-cache"
BIN_NAME = "sampo-github-action"
REGISTRY = "registry+https://github.com/rust-lang/crates.io-index"


def output(name, value):
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as handle:
        handle.write(f"{name}={value}\n")


def parameters():
    version = os.environ["SAMPO_VERSION"]
    digest = os.environ["EXPECTED_SHA256"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Version must be an exact stable version")
    if not re.fullmatch(r"[0-9a-f]{64}", digest):
        raise ValueError("Expected SHA-256 must be 64 lowercase hexadecimal characters")
    return version, digest


def stage_path():
    return Path(os.environ["GITHUB_WORKSPACE"]) / STAGE_NAME


def safe_home(path):
    root = Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
    home = Path(path)
    if home.is_symlink() or not home.is_dir():
        raise ValueError("Cargo home must be an existing non-symlink directory")
    resolved = home.resolve(strict=True)
    if resolved == root or root not in resolved.parents:
        raise ValueError("Cargo home must be inside RUNNER_TEMP")
    return resolved


def file_sha(path):
    if path.is_symlink() or not path.is_file() or not os.access(path, os.X_OK):
        raise ValueError(f"Not a regular executable: {path.name}")
    return hashlib.sha256(path.read_bytes()).hexdigest()


def package_key(version):
    return f"{BIN_NAME} {version} ({REGISTRY})"


def metadata(home, version):
    key = package_key(version)
    meta_file = home / ".crates2.json"
    if meta_file.is_symlink() or not meta_file.is_file():
        raise ValueError("Cargo installation metadata is missing")
    data = json.loads(meta_file.read_text(encoding="utf-8"))
    info = data["installs"][key]
    if (info.get("bins") != [BIN_NAME] or info.get("version_req") != f"={version}"
            or info.get("target") != "aarch64-apple-darwin"):
        raise ValueError("Cargo installation metadata does not match the requested binary")
    allowed = ("version_req", "bins", "features", "all_features", "no_default_features", "profile", "target", "rustc")
    return key, {name: info[name] for name in allowed if name in info}


def init():
    parameters()
    if os.uname().sysname != "Darwin" or os.uname().machine != "arm64":
        raise ValueError("This action requires a macOS ARM64 runner")
    mode = os.environ["MODE"]
    if mode not in ("restore", "save"):
        raise ValueError("Mode must be restore or save")
    home = safe_home(os.environ["INPUT_CARGO_HOME"]) if mode == "save" else None
    stage = stage_path()
    if stage.exists() or stage.is_symlink():
        raise ValueError("Cache staging path already exists in the checkout")
    stage.mkdir(mode=0o700)
    output("stage-owned", "true")
    if mode == "restore":
        home = Path(tempfile.mkdtemp(prefix="sampo-action-", dir=os.environ["RUNNER_TEMP"]))
        (home / "bin").mkdir()
        with open(os.environ["GITHUB_PATH"], "a", encoding="utf-8") as handle:
            handle.write(f"{home / 'bin'}\n")
    output("cargo-home", str(home))


def restore():
    version, expected = parameters()
    home = safe_home(os.environ["CARGO_HOME_TO_USE"])
    if os.environ.get("CACHE_HIT") != "true":
        print("Sampo cache miss: upstream Action will install normally")
        output("cache-hit", "false")
        return
    stage = stage_path()
    if stage.is_symlink() or not stage.is_dir():
        raise ValueError("Cache staging directory is invalid")
    if (stage / "bin").is_symlink() or not (stage / "bin").is_dir():
        raise ValueError("Cached binary directory is invalid")
    binary = stage / "bin" / BIN_NAME
    if file_sha(binary) != expected:
        raise ValueError("Cached Sampo binary checksum does not match the trusted digest")
    key, info = metadata(stage, version)
    expected_toml = f'[v1]\n{json.dumps(key)} = ["{BIN_NAME}"]\n'
    manifest = stage / ".crates.toml"
    if manifest.is_symlink() or manifest.read_text(encoding="utf-8") != expected_toml:
        raise ValueError("Cached Cargo manifest is invalid")
    if set(json.loads((stage / ".crates2.json").read_text(encoding="utf-8"))["installs"]) != {key}:
        raise ValueError("Cached Cargo metadata contains extra packages")
    if (home / "bin").is_symlink() or not (home / "bin").is_dir():
        raise ValueError("Destination binary directory is invalid")
    for dest in (home / "bin" / BIN_NAME, home / ".crates.toml", home / ".crates2.json"):
        if dest.exists() or dest.is_symlink():
            raise ValueError("Refusing to overwrite Cargo installation files")
    shutil.copy2(binary, home / "bin" / BIN_NAME)
    (home / ".crates.toml").write_text(expected_toml, encoding="utf-8")
    (home / ".crates2.json").write_text(json.dumps({"installs": {key: info}}), encoding="utf-8")
    print("Restored Sampo cache with verified SHA-256")
    output("cache-hit", "true")


def stage_save():
    version, expected = parameters()
    if os.environ.get("CACHE_HIT") == "true":
        print("Sampo cache hit: no save needed")
        output("eligible", "false")
        return
    if os.environ.get("GITHUB_REF") != "refs/heads/main" or os.environ.get("GITHUB_EVENT_NAME") not in ("push", "workflow_dispatch"):
        print("Not a trusted main push or dispatch: skip cache save")
        output("eligible", "false")
        return
    home = safe_home(os.environ["CARGO_HOME_TO_USE"])
    if (home / "bin").is_symlink() or not (home / "bin").is_dir():
        raise ValueError("Cargo binary directory is invalid")
    binary = home / "bin" / BIN_NAME
    if file_sha(binary) != expected:
        print("Fresh upstream binary differs from the trusted digest: do not cache it")
        output("eligible", "false")
        return
    key, info = metadata(home, version)
    stage = stage_path()
    if stage.is_symlink() or not stage.is_dir():
        raise ValueError("Cache staging directory is invalid")
    (stage / "bin").mkdir()
    shutil.copy2(binary, stage / "bin" / BIN_NAME)
    (stage / ".crates.toml").write_text(f'[v1]\n{json.dumps(key)} = ["{BIN_NAME}"]\n', encoding="utf-8")
    (stage / ".crates2.json").write_text(json.dumps({"installs": {key: info}}), encoding="utf-8")
    output("eligible", "true")


def cleanup():
    stage = stage_path()
    if stage.is_symlink():
        raise ValueError("Refusing to remove a symlink staging directory")
    if stage.is_dir():
        shutil.rmtree(stage)


def main():
    {"init": init, "restore": restore, "stage-save": stage_save, "cleanup": cleanup}[sys.argv[1]]()


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, json.JSONDecodeError) as error:
        print(f"Sampo macOS cache: {error}", file=sys.stderr)
        sys.exit(1)
