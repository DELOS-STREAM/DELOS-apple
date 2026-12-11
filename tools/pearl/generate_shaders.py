#!/usr/bin/env python3
"""Generates DELOS Pearl's network kernels from igv's unchanged FSRCNNX mpv shader file.

    python3 tools/pearl/generate_shaders.py            # write the two generated files
    python3 tools/pearl/generate_shaders.py --check    # exit 1 if they are not up to date

Input: ThirdParty/fsrcnnx/FSRCNNX_x2_8-0-4-1.glsl (release 1.1, LGPL-3.0). Output:
Packages/DelosKit/Sources/DelosMedia/PearlNetwork.metal (one compute kernel per pass or pair of passes) and
PearlNetwork.swift (the passes' kernels and textures, in order).

The passes are read as DELOS for Android's Pearl.java reads them (Pearl.java:89-114): every `//!HOOK` block with a
`//!SAVE` and a `vec4 hook()` is one pass; the aggregation pass, which saves nothing, is left out (MetalPearl's
combine kernel replaces it). Two consecutive passes with the same `//!BIND` list (the two 4-channel halves of an
8-channel layer) become one kernel with two outputs, which shares their texture reads. Every line of a pass body must be
one of the forms this file uses; anything else fails, so a different network file cannot be translated wrongly.
The weights are copied as the file writes them (the same decimal literals); the arithmetic is in half precision like
Android's mediump passes, and texture reads clamp to the edge like its clamped `textureOffset`.

Standard library only.
"""
from __future__ import annotations

import hashlib
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "ThirdParty/fsrcnnx/FSRCNNX_x2_8-0-4-1.glsl"
METAL = ROOT / "Packages/DelosKit/Sources/DelosMedia/PearlNetwork.metal"
SWIFT = ROOT / "Packages/DelosKit/Sources/DelosMedia/PearlNetwork.swift"

NUMBER = r"-?\d+(?:\.\d+)?"
NUMBERS = rf"{NUMBER}(?:\s*,\s*{NUMBER})*"
OFFSET = rf"(?:vec2\(\s*({NUMBER})\s*,\s*({NUMBER})\s*\)|(0))"
BIAS = re.compile(rf"^vec4 res = vec4\(({NUMBERS})\);$")
SCALAR_TAP = re.compile(rf"^res \+= vec4\(({NUMBERS})\) \* float\((\w+)_texOff\({OFFSET}\)\);$")
MATRIX_TAP = re.compile(rf"^res \+= mat4(?:x4)?\(({NUMBERS})\) \* (\w+)_texOff\({OFFSET}\);$")
RESIDUAL = re.compile(rf"^res \+= (\w+)_texOff\({OFFSET}\);$")
PRELU = re.compile(rf"^res = max\(res, vec4\(0\.0\)\) \+ vec4\(({NUMBERS})\) \* min\(res, vec4\(0\.0\)\);$")
RETURN = re.compile(r"^return (?:res|vec4\(res\));$")


@dataclass
class Tap:
    texture: str
    dx: int
    dy: int
    weights: list[str] | None  # 4 (a scalar input) or 16 (a matrix, column-major as GLSL's mat4); None: added as it is

    @property
    def key(self) -> tuple[str, int, int]:
        return (self.texture, self.dx, self.dy)


@dataclass
class Pass:
    desc: str
    binds: list[str]
    save: str
    bias: list[str]
    taps: list[Tap] = field(default_factory=list)
    prelu: list[str] | None = None


def numbers(text: str, count: int) -> list[str]:
    values = [v.strip() for v in text.split(",")]
    if len(values) != count:
        raise ValueError(f"expected {count} numbers, found {len(values)}")
    return values


def offset(match: re.Match, first: int) -> tuple[int, int]:
    dx, dy, zero = match.group(first), match.group(first + 1), match.group(first + 2)
    if zero is not None:
        return 0, 0
    if float(dx) != int(float(dx)) or float(dy) != int(float(dy)):
        raise ValueError("a tap offset that is not a whole texel")
    return int(float(dx)), int(float(dy))


def parse(text: str) -> list[Pass]:
    passes: list[Pass] = []
    for block in text.split("//!HOOK")[1:]:
        save = re.search(r"//!SAVE (\w+)", block)
        if not save or "vec4 hook()" not in block:
            continue
        desc = re.search(r"//!DESC (.+)", block)
        binds = re.findall(r"//!BIND (\w+)", block)
        body = block[block.index("vec4 hook()"):]
        body = body[body.index("{") + 1:body.rindex("}")]
        lines = [line.strip() for line in body.splitlines() if line.strip()]
        bias = BIAS.match(lines[0])
        if not bias:
            raise ValueError(f"{save.group(1)}: the first line is not the bias: {lines[0]}")
        p = Pass(desc.group(1).strip() if desc else save.group(1), binds, save.group(1), numbers(bias.group(1), 4))
        if not RETURN.match(lines[-1]):
            raise ValueError(f"{p.save}: the last line is not the return: {lines[-1]}")
        for line in lines[1:-1]:
            if m := SCALAR_TAP.match(line):
                p.taps.append(Tap(m.group(2), *offset(m, 3), numbers(m.group(1), 4)))
            elif m := MATRIX_TAP.match(line):
                p.taps.append(Tap(m.group(2), *offset(m, 3), numbers(m.group(1), 16)))
            elif m := RESIDUAL.match(line):
                p.taps.append(Tap(m.group(1), *offset(m, 2), None))
            elif m := PRELU.match(line):
                if p.prelu is not None:
                    raise ValueError(f"{p.save}: two activations")
                p.prelu = numbers(m.group(1), 4)
            else:
                raise ValueError(f"{p.save}: unknown line: {line}")
        for tap in p.taps:
            if tap.texture not in binds:
                raise ValueError(f"{p.save}: reads {tap.texture}, which it does not bind")
            if (tap.texture == "LUMA") != (tap.weights is not None and len(tap.weights) == 4):
                raise ValueError(f"{p.save}: LUMA is read as a scalar and only LUMA")
        passes.append(p)
    if not passes or passes[-1].save != "SUBCONV1":
        raise ValueError("FSRCNNX shader layout: the last pass must save SUBCONV1")
    return passes


def groups(passes: list[Pass]) -> list[list[Pass]]:
    """Pearl.java:104-111: consecutive passes over the same textures are drawn as one."""
    out: list[list[Pass]] = []
    i = 0
    while i < len(passes):
        pair = i + 1 < len(passes) and passes[i].binds == passes[i + 1].binds
        out.append(passes[i:i + (2 if pair else 1)])
        i += 2 if pair else 1
    return out


def literal(value: str) -> str:
    return value + ("h" if "." in value else ".0h")


def vec(values: list[str]) -> str:
    return "half4(" + ", ".join(literal(v) for v in values) + ")"


def tap_name(key: tuple[str, int, int]) -> str:
    texture, dx, dy = key

    def part(v: int) -> str:
        return f"m{-v}" if v < 0 else f"{v}"

    return f"{texture.lower()}_{part(dx)}_{part(dy)}"


def kernel(index: int, group: list[Pass]) -> str:
    binds = group[0].binds
    params = [f"texture2d<half, access::read> {b} [[texture({i})]]" for i, b in enumerate(binds)]
    params += [f"texture2d<half, access::write> {p.save} [[texture({len(binds) + i})]]" for i, p in enumerate(group)]
    params.append("uint2 gid [[thread_position_in_grid]]")
    descs = " + ".join(p.desc for p in group)
    lines = [f"// {descs}", f"kernel void pearlPass{index}(" + ",\n        ".join(params) + ") {",
             f"    const int2 size = int2({group[0].save}.get_width(), {group[0].save}.get_height());",
             "    if (int(gid.x) >= size.x || int(gid.y) >= size.y) return;",
             "    const int2 p = int2(gid);"]
    seen: list[tuple[str, int, int]] = []
    for pass_ in group:
        for tap in pass_.taps:
            if tap.key not in seen:
                seen.append(tap.key)
    for key in seen:
        texture, dx, dy = key
        read = f"{texture}.read(pearlTexel(p, int2({dx}, {dy}), size))"
        lines.append(f"    const half{'' if texture == 'LUMA' else '4'} {tap_name(key)} = {read}{'.r' if texture == 'LUMA' else ''};")
    for i, pass_ in enumerate(group):
        res = f"res{i}"
        lines.append(f"    half4 {res} = {vec(pass_.bias)};")
        for tap in pass_.taps:
            name = tap_name(tap.key)
            if tap.weights is None:
                lines.append(f"    {res} += {name};")
            elif len(tap.weights) == 4:
                lines.append(f"    {res} += {vec(tap.weights)} * {name};")
            else:
                columns = ", ".join(vec(tap.weights[c * 4:c * 4 + 4]) for c in range(4))
                lines.append(f"    {res} += half4x4({columns}) * {name};")
        if pass_.prelu is not None:
            lines.append(f"    {res} = max({res}, half4(0.0h)) + {vec(pass_.prelu)} * min({res}, half4(0.0h));")
        lines.append(f"    {pass_.save}.write({res}, gid);")
    lines.append("}")
    return "\n".join(lines)


def generate(text: str) -> tuple[str, str]:
    digest = hashlib.sha256(text.encode("utf-8")).hexdigest()
    notice = [line for line in text.splitlines() if line.startswith("//")]
    notice = notice[:notice.index(next(line for line in notice if line.startswith("//!")))]
    grouped = groups(parse(text))
    header = (f"// Generated by tools/pearl/generate_shaders.py from ThirdParty/fsrcnnx/FSRCNNX_x2_8-0-4-1.glsl\n"
              f"// (SHA-256 {digest}) - do not edit by hand.\n")
    metal = [header + "//\n// The network's weights and graph are igv's, under the file's licence:\n//\n"
             + "\n".join(line.rstrip() for line in notice).rstrip() + "\n",
             "#include <metal_stdlib>\nusing namespace metal;\n",
             "// The texel at p + offset, clamped into the texture (the network's edge rule).",
             "static inline uint2 pearlTexel(int2 p, int2 offset, int2 size) {",
             "    return uint2(clamp(p + offset, int2(0), size - 1));",
             "}\n"]
    metal += [kernel(i, g) + "\n" for i, g in enumerate(grouped)]
    textures: list[str] = []
    for g in grouped:
        for p in g:
            if p.save not in textures:
                textures.append(p.save)
    swift = [header,
             "/// DELOS Pearl's network passes (PearlNetwork.metal), in the order they run: each kernel reads `reads` and writes",
             "/// `writes`, all at the stream's size. LUMA is the stream's luma (one channel); the rest hold four channels each.",
             "enum PearlNetwork {",
             "    struct Pass: Sendable {",
             "        let kernel: String",
             "        let reads: [String]",
             "        let writes: [String]",
             "    }",
             "",
             "    static let passes: [Pass] = ["]
    for i, g in enumerate(grouped):
        reads = ", ".join(f'"{b}"' for b in g[0].binds)
        writes = ", ".join(f'"{p.save}"' for p in g)
        swift.append(f'        Pass(kernel: "pearlPass{i}", reads: [{reads}], writes: [{writes}]),')
    swift += ["    ]", "",
              "    /// The four-channel feature maps the passes save, in the order they are first written.",
              "    static let featureMaps = [" + ", ".join(f'"{t}"' for t in textures) + "]",
              "}", ""]
    return "\n".join(metal), "\n".join(swift)


def main() -> int:
    check = "--check" in sys.argv[1:]
    metal, swift = generate(SOURCE.read_text(encoding="utf-8"))
    stale = [path for path, text in ((METAL, metal), (SWIFT, swift))
             if not path.exists() or path.read_text(encoding="utf-8") != text]
    if check:
        for path in stale:
            print(f"{path.relative_to(ROOT)} is not up to date; run tools/pearl/generate_shaders.py", file=sys.stderr)
        return 1 if stale else 0
    for path, text in ((METAL, metal), (SWIFT, swift)):
        path.write_text(text, encoding="utf-8")
        print(path.relative_to(ROOT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
