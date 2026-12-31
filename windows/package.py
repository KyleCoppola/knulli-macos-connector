"""Build an unsigned Windows preview from a fresh, reviewed source ZIP. Run from a full checkout."""
from pathlib import Path
from zipfile import ZipFile
import runpy
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
TOOLS = runpy.run_path(str(ROOT / "scripts/release-audit.py"))
require = TOOLS["require"]
archive = TOOLS["archive"]
VERSION = "1.0.0-preview.1"
NAME = f"Knulli-Connector-{VERSION}-Windows-x64"
EXE = "KnulliConnector.exe"


def main():
    files, _, names = TOOLS["source"](for_archive=True)
    dist = ROOT / "dist"
    dist.mkdir(exist_ok=True)
    require(dist.resolve() == dist, "Use an unlinked dist directory.")
    work = Path(tempfile.mkdtemp(prefix="windows.", dir=dist))
    out = work / "assets"
    out.mkdir()
    source = out / f"{NAME}-source.zip"
    sums = archive(source, {name: files[name] for name in names})
    with ZipFile(source) as package:
        package.extractall(work / "clean")
    project = work / "clean" / "windows"
    subprocess.run(["dotnet", "build", "KnulliConnector.csproj", "-c", "Release", "--warnaserror",
                    "-p:NuGetAudit=true", "-p:NuGetAuditMode=all"], cwd=project, check=True)
    build = project / "bin" / "Release" / "net48"
    require({p.name for p in build.iterdir()} == {EXE, EXE + ".config"}, "Unexpected build outputs.")
    payload = {}
    for name in (EXE, EXE + ".config"):
        path = build / name
        require(path.is_file() and path.resolve() == path, "Unexpected linked output.")
        data = path.read_bytes()
        TOOLS["scan"](name, data)
        for encoding in ("ascii", "utf-16-le", "utf-16-be"):
            require(".pdb".encode(encoding) not in data.lower(), "Review debug symbols.")
        payload[name] = data
    require(VERSION.encode("utf-16-le") in payload[EXE], "Check the Windows product version.")
    payload["LICENSE.txt"] = files["LICENSE"]
    payload["START-HERE.txt"] = files["windows/START-HERE.txt"]
    payload["Source/" + source.name] = source.read_bytes()
    sums += archive(out / f"{NAME}.zip", payload)
    (out / "SHA256SUMS").write_bytes(sums.encode("ascii"))
    print("Unsigned local preview. Review and test before any distribution.")
    print(out)


if __name__ == "__main__":
    main()
