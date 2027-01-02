#!/usr/bin/env python3
"""Checks the String Catalogs of DELOS for Apple: every string name the Swift code looks up is in the package's catalog,
every entry of it and of the app's Info.plist catalog has all ten languages, every entry is listed in
tools/l10n/keys.txt or tools/l10n/apple_only.json (import_android.py regenerates the catalog from them, so an entry
added by hand would be lost), and no text names DELOS for Android's platform (Android, Snapdragon, SGSR, MediaCodec,
Vulkan): Apple texts use the neutral strings.

A name is looked up when it is a string literal in the name argument of L("name"), LPlural("name", count) or of a
helper that hands one of its String parameters to them (`word(_ key: String) { Text(L(key)) }` makes
`word("stream_menu_screenshot")` a lookup), including both sides of a conditional (`L(saved ? "a" : "b")`).
An interpolated name (`L("video_scale_mode_\\(mode)")`) must match at least one catalog entry.

    python3 tools/l10n/check_usage.py

Exit code 0: all hold; 1: a problem (one line each). Standard library only.
"""
from __future__ import annotations

import json
import re
import sys
from dataclasses import dataclass
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import import_xbox  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
SOURCES = ROOT / "Packages/DelosKit/Sources"
CATALOG = ROOT / "Packages/DelosKit/Sources/DelosUI/Resources/Localizable.xcstrings"
INFO_PLIST = ROOT / "App/Shared/InfoPlist.xcstrings"
KEYS = ROOT / "tools/l10n/keys.txt"
APPLE_ONLY = ROOT / "tools/l10n/apple_only.json"
LANGUAGES = {"en", "cs", "de", "es", "fr", "ja", "ko", "pt-BR", "uk", "zh-Hans"}
NAME = re.compile(r"[a-z0-9_]+")
# An interpolation in a name template; its value is any run of name characters
HOLE = "\x00"
ANDROID_ONLY = re.compile(r"Android|Snapdragon|SGSR|MediaCodec|Vulkan|Adreno|Qualcomm|ColorOS|Chromecast", re.IGNORECASE)
# The lookups themselves: the name is their first argument
LOOKUPS = {"L": {0}, "LPlural": {0}, "XP": {0}}


@dataclass
class Token:
    kind: str  # "id", "str" or "punct"
    text: str  # identifier, punctuation or the string's value (an interpolation is HOLE)
    line: int


def tokens(source: str) -> list[Token]:
    """The identifiers, string literals and punctuation of Swift [source], without comments. The code inside a string's
    interpolation follows the string's own token, so a lookup there is found too."""
    out: list[Token] = []
    _scan(source, 0, out, until_paren=False)
    return out


def _scan(src: str, i: int, out: list[Token], until_paren: bool) -> int:
    depth = 0
    while i < len(src):
        c = src[i]
        if src.startswith("//", i):
            i = src.find("\n", i)
            i = len(src) if i < 0 else i
        elif src.startswith("/*", i):
            nest, i = 1, i + 2
            while i < len(src) and nest:
                if src.startswith("/*", i):
                    nest, i = nest + 1, i + 2
                elif src.startswith("*/", i):
                    nest, i = nest - 1, i + 2
                else:
                    i += 1
        elif c == '"':
            i = _string(src, i, out)
        elif c.isalpha() or c == "_":
            j = i
            while j < len(src) and (src[j].isalnum() or src[j] == "_"):
                j += 1
            out.append(Token("id", src[i:j], src.count("\n", 0, i) + 1))
            i = j
        elif c.isspace() or c.isdigit():
            i += 1
        else:
            if until_paren:
                if c == "(":
                    depth += 1
                elif c == ")":
                    if depth == 0:
                        return i + 1
                    depth -= 1
            out.append(Token("punct", c, src.count("\n", 0, i) + 1))
            i += 1
    return i


def _string(src: str, i: int, out: list[Token]) -> int:
    """Reads the string literal at [i] (single or triple quoted) into [out]; returns the index after it."""
    line = src.count("\n", 0, i) + 1
    quote = '"""' if src.startswith('"""', i) else '"'
    i += len(quote)
    value: list[str] = []
    inner: list[Token] = []
    while i < len(src) and not src.startswith(quote, i):
        if src[i] == "\\" and i + 1 < len(src):
            if src[i + 1] == "(":
                value.append(HOLE)
                i = _scan(src, i + 2, inner, until_paren=True)
                continue
            value.append(src[i:i + 2])
            i += 2
            continue
        value.append(src[i])
        i += 1
    out.append(Token("str", "".join(value), line))
    out.extend(inner)
    return i + len(quote)


def call_args(toks: list[Token], start: int) -> tuple[list[tuple[str | None, list[Token]]], int]:
    """The arguments of the call whose "(" is toks[start]: (label or None, its tokens at the argument's top level and
    below), and the index after the ")"."""
    args: list[tuple[str | None, list[Token]]] = []
    current: list[Token] = []
    depth, i = 0, start + 1
    while i < len(toks):
        t = toks[i]
        if t.kind == "punct" and t.text in "([{":
            depth += 1
        elif t.kind == "punct" and t.text in ")]}":
            if depth == 0:
                break
            depth -= 1
        if depth == 0 and t.kind == "punct" and t.text == ",":
            args.append(_labelled(current))
            current = []
        else:
            current.append(t)
        i += 1
    if current:
        args.append(_labelled(current))
    return args, i + 1


def _labelled(arg: list[Token]) -> tuple[str | None, list[Token]]:
    if len(arg) >= 2 and arg[0].kind == "id" and arg[1].kind == "punct" and arg[1].text == ":":
        return arg[0].text, arg[2:]
    return None, arg


def top_level(arg: list[Token]) -> list[Token]:
    """The tokens of [arg] outside any brackets that can be its value: a literal alone, a side of a conditional or the
    fallback of `??`, but not a conditional's condition (`mode == "off" ? "a" : "b"` gives "a" and "b")."""
    segments: list[list[Token]] = [[]]
    found, depth = [], 0
    for t in arg:
        if t.kind == "punct" and t.text in "([{":
            depth += 1
        elif t.kind == "punct" and t.text in ")]}":
            depth -= 1
        elif depth == 0 and t.kind == "punct" and t.text in "?:":
            if t.text == "?":
                segments[-1] = []  # a condition
            segments.append([])
        elif depth == 0:
            segments[-1].append(t)
    for segment in segments:
        found.extend(segment)
    return found


def name_slots(toks: list[Token], lookups: dict[str, set]) -> list[list[Token]]:
    """The name arguments of every call to one of [lookups] (name -> its name slots: an index of an unlabelled argument
    or a label)."""
    found = []
    for i, t in enumerate(toks[:-1]):
        nxt = toks[i + 1]
        if t.kind != "id" or t.text not in lookups or nxt.kind != "punct" or nxt.text != "(":
            continue
        if i and toks[i - 1].kind == "id" and toks[i - 1].text == "func":
            continue
        args, _ = call_args(toks, i + 1)
        for index, (label, arg) in enumerate(args):
            if (label is None and index in lookups[t.text]) or (label is not None and label in lookups[t.text]):
                found.append(top_level(arg))
    return found


def helpers(files: dict[str, list[Token]]) -> dict[str, set]:
    """[LOOKUPS] and every function that passes one of its String parameters on to a lookup (repeated, so a helper of a
    helper counts): name -> its name slots."""
    definitions = []
    for toks in files.values():
        for i, t in enumerate(toks[:-2]):
            if not (t.kind == "id" and t.text == "func" and toks[i + 1].kind == "id"):
                continue
            j = i + 2
            if toks[j].kind == "punct" and toks[j].text == "<":  # generic parameters
                while j < len(toks) and not (toks[j].kind == "punct" and toks[j].text == ">"):
                    j += 1
                j += 1
            if j >= len(toks) or toks[j].text != "(":
                continue
            args, end = call_args(toks, j)
            params = []
            for index, (label, arg) in enumerate(args):
                head = [x.text for x in arg]
                if label is not None:  # `name: String`: the label is the parameter
                    params.append((label, label, head))
                elif len(arg) >= 3 and arg[0].kind == "id" and arg[1].kind == "id" and arg[2].text == ":":
                    params.append((None if arg[0].text == "_" else arg[0].text, arg[1].text, head[3:]))
            k = end
            while k < len(toks) and toks[k].text != "{":
                if toks[k].text in ("}", "func", "var", "let"):  # a protocol requirement without a body
                    k = len(toks)
                    break
                k += 1
            if k >= len(toks):
                continue
            body, depth = [], 0
            for x in toks[k:]:
                body.append(x)
                if x.kind == "punct" and x.text == "{":
                    depth += 1
                elif x.kind == "punct" and x.text == "}":
                    depth -= 1
                    if depth == 0:
                        break
            slots = [(index if label is None else label, inner) for index, (label, inner, kind) in enumerate(params)
                     if "String" in kind]
            definitions.append((toks[i + 1].text, slots, body))
    lookups = {name: set(slots) for name, slots in LOOKUPS.items()}
    changed = True
    while changed:
        changed = False
        for name, slots, body in definitions:
            for arg in name_slots(body, lookups):
                for slot, param in slots:
                    if any(x.kind == "id" and x.text == param for x in arg) and slot not in lookups.setdefault(name, set()):
                        lookups[name].add(slot)
                        changed = True
    return lookups


def used_names(sources: Path) -> tuple[dict[str, str], dict[str, str]]:
    """The names the Swift code under [sources] looks up -> the first file:line, and its name templates (with HOLE where
    it interpolates) -> the first file:line."""
    return scan({str(file.relative_to(ROOT)): file.read_text(encoding="utf-8") for file in sorted(sources.rglob("*.swift"))})


def scan(sources: dict[str, str]) -> tuple[dict[str, str], dict[str, str]]:
    """[used_names] of Swift sources given as file name -> text."""
    files = {name: tokens(text) for name, text in sources.items()}
    lookups = helpers(files)
    names: dict[str, str] = {}
    templates: dict[str, str] = {}
    for file, toks in files.items():
        for arg in name_slots(toks, lookups):
            for t in arg:
                if t.kind != "str":
                    continue
                where = f"{file}:{t.line}"
                if NAME.fullmatch(t.text):
                    names.setdefault(t.text, where)
                elif HOLE in t.text and NAME.fullmatch(t.text.replace(HOLE, "")):
                    templates.setdefault(t.text, where)
    return names, templates


def unmatched(templates: dict[str, str], catalog: dict) -> list[str]:
    """Every interpolated name that matches no catalog entry."""
    strings = catalog.get("strings", {})
    found = []
    for template, where in sorted(templates.items()):
        pattern = re.compile("[a-z0-9_]+".join(re.escape(part) for part in template.split(HOLE)))
        if not any(pattern.fullmatch(name) for name in strings):
            shown = template.replace(HOLE, "\\(…)")
            found.append(f"{where}: no catalog entry matches '{shown}'")
    return found


def unlisted(catalog: dict, listed: set[str]) -> list[str]:
    """Every catalog entry that neither keys.txt nor apple_only.json lists: the next import would drop it."""
    return [f"{CATALOG.relative_to(ROOT)}: '{name}' is not in tools/l10n/keys.txt or apple_only.json; the next import "
            "drops it" for name in sorted(set(catalog.get("strings", {})) - listed)]


def listed_names() -> set[str]:
    keys = {line.strip() for line in KEYS.read_text(encoding="utf-8").splitlines()
            if line.strip() and not line.startswith("#")}
    return keys | set(json.loads(APPLE_ONLY.read_text(encoding="utf-8")))


def problems(names: dict[str, str], catalog: dict) -> list[str]:
    found = []
    strings = catalog.get("strings", {})
    for name, where in sorted(names.items()):
        entry = strings.get(name)
        if entry is None:
            found.append(f"{where}: '{name}' is not in the catalog; add it to tools/l10n/keys.txt and run import_android.py")
            continue
        missing = sorted(LANGUAGES - set(entry.get("localizations", {})))
        if missing:
            found.append(f"{where}: '{name}' has no {', '.join(missing)} text")
    return found


def incomplete(catalog: dict, file: str) -> list[str]:
    """Every entry of [catalog] that lacks a language."""
    found = []
    for name, entry in sorted(catalog.get("strings", {}).items()):
        missing = sorted(LANGUAGES - set(entry.get("localizations", {})))
        if missing:
            found.append(f"{file}: '{name}' has no {', '.join(missing)} text")
    return found


def texts(node: object) -> list[str]:
    """Every text of a catalog entry: its string units, its plural and substitution variations."""
    if isinstance(node, dict):
        unit = node.get("stringUnit")
        own = [unit["value"]] if isinstance(unit, dict) and "value" in unit else []
        return own + [text for key, value in node.items() if key != "stringUnit" for text in texts(value)]
    return []


def android_only(catalog: dict, file: str) -> list[str]:
    """Every entry of [catalog] whose text in some language names DELOS for Android's platform."""
    found = []
    for name, entry in sorted(catalog.get("strings", {}).items()):
        for language, localization in sorted(entry.get("localizations", {}).items()):
            words = sorted({m.group(0) for text in texts(localization) for m in ANDROID_ONLY.finditer(text)})
            if words:
                found.append(f"{file}: '{name}' ({language}) names {', '.join(words)}; use a platform-neutral string")
    return found


def main() -> int:
    catalog = json.loads(CATALOG.read_text(encoding="utf-8"))
    info = json.loads(INFO_PLIST.read_text(encoding="utf-8"))
    names, templates = used_names(SOURCES)
    # The XBOX part's texts are Swift source of their own (import_xbox.py)
    xbox = {name: {"localizations": {language: {"stringUnit": {"value": text}} for language, text in texts.items()}}
            for name, texts in import_xbox.read(import_xbox.FILE.read_text(encoding="utf-8")).items()}
    twice = [f"'{name}' is in the catalog and in XboxTexts.swift" for name in sorted(set(xbox) & set(catalog["strings"]))]
    known = {"strings": catalog["strings"] | xbox}
    found = twice + problems(names, known) + unmatched(templates, known) + unlisted(catalog, listed_names())
    for file, entries in ((CATALOG, catalog), (INFO_PLIST, info), (import_xbox.FILE, {"strings": xbox})):
        where = str(file.relative_to(ROOT))
        found += incomplete(entries, where) + android_only(entries, where)
    for line in found:
        print(line)
    print(f"check_usage: {len(names)} names used, {len(found)} problem(s)", file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
