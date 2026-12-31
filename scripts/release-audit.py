"""Check the reviewed publication list, create a source ZIP or inspect a signed QA app."""
import argparse
from hashlib import sha256
from pathlib import Path
import re
import subprocess
import tempfile
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = "scripts/release-files.txt"
WINDOWS = "windows/release-files.txt"
# The Windows icon wraps PNG artwork from the original Mac icon.
ASSETS = {
    "windows/transfer.png": "b2c8b8d23b12379ce0514a52cc16ee13a97bea2a0d7e1a83d109f55554b26827",
    "windows/Connector.ico": "8f6ad0336a114436178c15f5b835e603ef8ec6a52be673744a57623d50f8b809",
    "docs/help.png": "15cd67c37388a5dfe088abd273676dd6b1fe15ee6de8243d0bb871a2c2b8316c",
    "docs/transfer.png": "05194d5f2b7eb214f20524e873e600e9aacaf37a637d33734def4cea80bfb5c0",
    "packaging/AppIcon.icns": "6d0e280ee60fb72a4e6057ceb62a34aa3801488b3a614154ea11125df47105a5",
    "packaging/MenuBarIcon.png": "b66891e952c33e460bb4f39a18b7dc39f457dcd4f6b0eb746da5fa608b6429f2",
}
# Scan raw bytes too. Mach-O debug paths can be invisible to the default macOS strings tool.
PATTERNS = {
    "Windows profile": rb"[A-Z]:[\\/]+Users[\\/]+[^\\/\s\x00]+[\\/]",
    "local path": rb"/(?:Users|home|var/folders|private/var/folders)/[^/\s\x00]+/",
    "email": rb"[\w.+-]+@(?!2x\.png\b)[\w-]+(?:\.[\w-]+)*\.[A-Za-z]{2,}\b",
    "SSH key": rb"ssh-(?:rsa|ed25519)\s+[A-Za-z0-9+/]{32,}",
    "private key": rb"-{5}BEGIN [A-Z0-9 ]*PRIVATE KEY-{5}",
    "access token": rb"(?:gh[pousr]_|github_pat_|xox[baprs]-|sk-(?:proj-)?|AKIA|ASIA)[A-Za-z0-9_-]{16,}",
    "hardcoded credential": rb"""(?:password|passphrase|api[_-]?key|secret|access[_-]?token)\s*["']?\s*[:=]\s*["'][^"'\s]{4,}""",
    "credentials in URL": rb"https?://[^/\s]+@",
    "private IPv4": rb"(?<![\d.])(?:192\.168|10\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01]))\.\d{1,3}\.\d{1,3}\b",
    "hardware address": rb"(?<![\da-f])(?:[\da-f]{2}:){5}[\da-f]{2}(?![\da-f])",
}
RULES = [(label, re.compile(pattern, re.IGNORECASE)) for label, pattern in PATTERNS.items()]


def require(condition, message):
    if not condition:
        raise SystemExit("Release audit stopped. " + message)


def scan(name, data):
    # Managed strings and Windows resources can begin at either byte offset.
    variants = [data]
    if b"\0" in data:
        for endian in ("utf-16-le", "utf-16-be"):
            for start in (0, 1):
                variants.append(data[start:].decode(endian, "replace").encode("ascii", "replace"))
    for value in variants:
        for label, pattern in RULES:
            require(not pattern.search(value), f"Review {label} in {name}.")
    for prefix in ("/" + "Users/", "/var/" + "folders/", str(Path.home()) + "/"):
        for encoding in ("utf-16-le", "utf-16-be", "utf-8"):
            require(prefix.encode(encoding) not in data, f"Local path in {name}.")


def read_input(name):
    path = ROOT / name
    require(path.is_file() and path.resolve() == path, f"Missing or linked input {name}.")
    data = path.read_bytes()
    if name in ASSETS:
        require(sha256(data).hexdigest() == ASSETS[name], f"Unreviewed artwork in {name}.")
    else:
        require(b"\0" not in data and len(data) < 512 * 1024, f"Unexpected binary or large input {name}.")
        try:
            data.decode("utf-8")
        except UnicodeError:
            require(False, f"Non-text input {name}.")
    scan(name, data)
    return data


def manifest(path):
    names = read_input(path).decode().splitlines()
    assets = {n for n in ASSETS if n.startswith("windows/") == (path == WINDOWS)}
    require(len(names) == len(set(names)) and assets.issubset(names) and path in names and "LICENSE" in names,
            "Invalid publication list.")
    for name in names:
        require(re.fullmatch(r"[A-Za-z0-9_./-]+", name) and not Path(name).is_absolute()
                and ".." not in Path(name).parts and name == Path(name).as_posix(), "Invalid publication path.")
        if name not in (".gitattributes", "LICENSE"):
            require((name.startswith("windows/") or name == ".github/workflows/windows.yml") ==
                    (path == WINDOWS), "Wrong platform list for " + name)
    return names


def source(for_archive=False):
    names = manifest(MANIFEST)
    # A standalone Mac source ZIP contains no Windows tree. A checkout must always audit both.
    windows = manifest(WINDOWS) if (ROOT / ".git").exists() or (ROOT / "windows").exists() else []
    expected = set(names) | set(windows)
    # Prevent SwiftPM from compiling an extra source file that is absent from the ZIP.
    for directory in ("Sources", "Tests"):
        actual = {p.relative_to(ROOT).as_posix() for p in (ROOT / directory).rglob("*.swift")}
        require(actual == {n for n in names if n.startswith(directory + "/") and n.endswith(".swift")},
                f"Review the Swift files in {directory} against {MANIFEST}.")
    if for_archive and (ROOT / ".git").exists():
        entries = subprocess.check_output(["git", "ls-files", "-c", "-z"], cwd=ROOT)
        git_files = {p.decode() for p in entries.split(b"\0") if p}
        require(git_files == expected, "Git paths differ from the publication list. Review git status locally.")
        require(not subprocess.check_output(["git", "ls-files", "-o", "--exclude-standard", "-z"], cwd=ROOT),
                "Review untracked files before packaging.")
        # A staged blob may be older than the reviewed working file.
        for line in subprocess.check_output(["git", "ls-files", "-s", "-z"], cwd=ROOT).split(b"\0"):
            if not line:
                continue
            header, name = line.split(b"\t", 1)
            mode, digest, stage = header.split()
            require(mode == (b"100755" if name.endswith(b".sh") else b"100644") and stage == b"0",
                    "Unexpected index entry or executable mode.")
            require(subprocess.check_output(["git", "cat-file", "blob", digest], cwd=ROOT) ==
                    read_input(name.decode()), "The Git index differs from the reviewed files. Review git diff.")
    files = {name: read_input(name) for name in dict.fromkeys(names + windows)}
    require(b".package(" not in files["Package.swift"], "Review Swift dependencies before release.")
    if windows:
        require(files["windows/LICENSE.txt"] == files["LICENSE"], "Windows license differs.")
    print(f"Checked {len(files)} source paths, including {len(set(files) & set(ASSETS))} approved assets.")
    return files, names, windows


def archive(path, files):
    with ZipFile(path, "x") as package:
        for name, data in files.items():
            # Fixed ZIP dates and modes. Never include UID, extended attributes or Finder metadata.
            entry = ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = (0o100755 if name.endswith(".sh") else 0o100644) << 16
            package.writestr(entry, data, compress_type=ZIP_DEFLATED)
    with ZipFile(path) as package:
        require(package.namelist() == list(files) and package.testzip() is None, "Bad ZIP manifest or CRC.")
        for entry in package.infolist():
            require(not entry.extra and not entry.comment and package.read(entry) == files[entry.filename],
                    "ZIP differs from reviewed source.")
    digest = sha256(path.read_bytes()).hexdigest()
    print(path)
    return f"{digest}  {path.name}\n"


def archives(files, mac, windows):
    dist = ROOT / "dist"
    dist.mkdir(exist_ok=True)
    require(dist.resolve() == dist, "Choose a local, unlinked dist folder.")
    output = Path(tempfile.mkdtemp(prefix="source.", dir=dist))
    sums = archive(output / "KnulliConnector-source.zip", {n: files[n] for n in mac})
    if windows:
        sums += archive(output / "KnulliConnector-Windows-source.zip", {n: files[n] for n in windows})
    (output / "SHA256SUMS").write_bytes(sums.encode())


def check_app(app, files):
    resources = {
        "Contents/Info.plist": "packaging/Info.plist",
        "Contents/Resources/AppIcon.icns": "packaging/AppIcon.icns",
        "Contents/Resources/MenuBarIcon.png": "packaging/MenuBarIcon.png",
        "Contents/Resources/LICENSE.txt": "LICENSE",
    }
    binary = "Contents/MacOS/KnulliConnector"
    expected = set(resources) | {binary, "Contents/PkgInfo", "Contents/_CodeSignature/CodeResources"}
    require(app.is_dir() and not app.is_symlink(), "Invalid QA app.")
    allowed_dirs = {str(parent) for name in expected for parent in Path(name).parents}
    actual = set()
    for path in app.rglob("*"):
        name = path.relative_to(app).as_posix()
        require(not path.is_symlink(), "Unexpected link in the QA app.")
        if path.is_dir():
            require(name in allowed_dirs, "Unexpected folder in the QA app.")
            continue
        require(path.is_file() and name in expected, "Unexpected file in the QA app.")
        actual.add(name)
        data = path.read_bytes()
        scan(name, data)
        if name in resources:
            require(files[resources[name]] == data, f"Unmatched app resource {name}.")
    require(actual == expected, "Incomplete QA bundle.")
    libraries = subprocess.check_output(["/usr/bin/otool", "-L", app / binary], text=True).splitlines()[1:]
    require(libraries and all(line.strip().startswith(("/usr/lib/", "/System/Library/")) for line in libraries),
            "Review non-system binary dependencies.")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", app], check=True)
    print(f"Checked {len(actual)} app files and {len(libraries)} system library references.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("check", "app", "archive"))
    parser.add_argument("bundle", nargs="?", type=Path)
    args = parser.parse_args()
    inputs, mac, windows = source(for_archive=args.action == "archive")
    if args.action == "archive":
        archives(inputs, mac, windows)
    elif args.action == "app":
        require(args.bundle, "Specify a QA app path.")
        check_app(args.bundle, inputs)
