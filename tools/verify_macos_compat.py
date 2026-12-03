#!/usr/bin/env python3
"""Verify architecture, minimum macOS version, and dylib relocation for a .app bundle."""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

MACHO_MAGICS = {
	b"\xbe\xba\xfe\xca",
	b"\xca\xfe\xba\xbe",
	b"\xce\xfa\xed\xfe",
	b"\xcf\xfa\xed\xfe",
	b"\xfe\xed\xfa\xce",
	b"\xfe\xed\xfa\xcf",
}

ALLOWED_SYSTEM_PREFIXES = (
	"/System/Library/",
	"/usr/lib/",
)


def run(command: list[str]) -> subprocess.CompletedProcess[str]:
	return subprocess.run(command, check=False, capture_output=True, text=True)


def parse_version(version_text: str) -> tuple[int, ...]:
	parts = [int(part) for part in re.findall(r"\d+", version_text)]
	while len(parts) < 3:
		parts.append(0)
	return tuple(parts[:3])


def macho_files(app_root: Path) -> list[Path]:
	found: list[Path] = []
	for path in sorted(app_root.rglob("*")):
		if not path.is_file() or path.is_symlink():
			continue
		try:
			with path.open("rb") as handle:
				header = handle.read(8)
		except OSError:
			continue
		if len(header) < 4 or header[:4] not in MACHO_MAGICS:
			continue
		# Skip Java class files, which share the universal Mach-O magic
		if header[:4] == b"\xca\xfe\xba\xbe" and len(header) >= 8 and int.from_bytes(header[4:8], "big") >= 30:
			continue
		found.append(path)
	return found


def inspect_binary(binary: Path, arch: str) -> tuple[list[str], list[str], list[str], list[str]]:
	archs_result = run(["lipo", "-archs", str(binary)])
	archs = archs_result.stdout.split() if archs_result.returncode == 0 else []

	otool_l = run(["otool", "-arch", arch, "-l", str(binary)])
	minos_versions: list[str] = []
	absolute_rpaths: list[str] = []

	lines = otool_l.stdout.splitlines()
	index = 0
	while index < len(lines):
		stripped = lines[index].strip()
		if stripped == "cmd LC_BUILD_VERSION":
			for lookahead in range(index + 1, min(index + 8, len(lines))):
				item = lines[lookahead].strip()
				if item.startswith("cmd "):
					break
				if item.startswith("minos "):
					minos_versions.append(item.split(None, 1)[1].strip())
		elif stripped == "cmd LC_VERSION_MIN_MACOSX":
			for lookahead in range(index + 1, min(index + 6, len(lines))):
				item = lines[lookahead].strip()
				if item.startswith("cmd "):
					break
				if item.startswith("version "):
					minos_versions.append(item.split(None, 1)[1].strip())
		elif stripped == "cmd LC_RPATH":
			for lookahead in range(index + 1, min(index + 5, len(lines))):
				item = lines[lookahead].strip()
				if item.startswith("cmd "):
					break
				if item.startswith("path "):
					rpath = item.removeprefix("path ").rsplit(" (offset ", 1)[0]
					if rpath.startswith("/"):
						absolute_rpaths.append(rpath)
		index += 1

	otool_deps = run(["otool", "-arch", arch, "-L", str(binary)])
	bad_deps: list[str] = []
	for line in otool_deps.stdout.splitlines():
		if not line[:1].isspace():
			continue
		dep = line.strip().split(" (compatibility", 1)[0]
		if dep.startswith("/") and not dep.startswith(ALLOWED_SYSTEM_PREFIXES):
			bad_deps.append(dep)

	return archs, minos_versions, bad_deps, absolute_rpaths


def main() -> int:
	parser = argparse.ArgumentParser(description=__doc__)
	parser.add_argument("--app", type=Path, required=True, help="Path to the staged .app bundle")
	parser.add_argument("--arch", default="x86_64", help="Required Mach-O architecture slice (default: x86_64)")
	parser.add_argument("--max-minos", default="13.0", help="Maximum allowed macOS deployment target (default: 13.0)")
	args = parser.parse_args()

	app_root = args.app.resolve()
	if not app_root.is_dir():
		print(f"ERROR: app bundle not found: {app_root}", file=sys.stderr)
		return 1

	max_minos = parse_version(args.max_minos)
	binaries = macho_files(app_root)
	if not binaries:
		print(f"ERROR: no Mach-O binaries found inside {app_root}", file=sys.stderr)
		return 1

	errors: list[str] = []
	highest_minos: tuple[int, ...] = (0, 0, 0)
	highest_minos_file = ""

	for binary in binaries:
		rel = binary.relative_to(app_root)
		archs, minos_versions, bad_deps, absolute_rpaths = inspect_binary(binary, args.arch)

		if args.arch not in archs:
			errors.append(f"[ARCH] {rel}: expected '{args.arch}', found {archs}")
			continue

		for version_text in minos_versions:
			parsed = parse_version(version_text)
			if parsed > highest_minos:
				highest_minos = parsed
				highest_minos_file = str(rel)
			if parsed > max_minos:
				errors.append(f"[MINOS] {rel}: minos {version_text} exceeds max allowed {args.max_minos}")

		for dep in bad_deps:
			errors.append(f"[DYLIB] {rel}: unrelocated non-system dependency {dep}")

		for rpath in absolute_rpaths:
			errors.append(f"[RPATH] {rel}: absolute rpath {rpath}")

	highest_str = ".".join(str(part) for part in highest_minos)
	print(f"Checked {len(binaries)} Mach-O files in {app_root.name}")
	print(f"Required arch: {args.arch} | Max allowed minos: {args.max_minos}")
	print(f"Highest observed minos: {highest_str} ({highest_minos_file or 'none'})")

	if errors:
		print(f"\nFAILED with {len(errors)} compatibility issue(s):", file=sys.stderr)
		for err in errors:
			print(f"  {err}", file=sys.stderr)
		return 1

	print("OK: all Mach-O binaries are Intel x86_64, relocated, and compatible with macOS <= " + args.max_minos)
	return 0


if __name__ == "__main__":
	raise SystemExit(main())
