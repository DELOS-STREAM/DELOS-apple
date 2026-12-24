#!/usr/bin/env python3
"""Tests of check_effects.py: python3 -m unittest discover -s tools/effects"""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check_effects as effects  # noqa: E402


def primitives(source):
    """The primitives found in a file with this [source]."""
    with tempfile.TemporaryDirectory() as root:
        folder = os.path.join(root, effects.SOURCES)
        os.makedirs(folder)
        with open(os.path.join(folder, "A.swift"), "w", encoding="utf-8") as file:
            file.write(source)
        return [primitive for _, primitive, _ in effects.occurrences(root)]


class CheckEffectsTest(unittest.TestCase):
    def test_comments_and_imports_do_not_count(self):
        text = "import Blur\n/* x.blur(radius: 3) \n */\nview.blur(radius: 3) // .blur(radius: 4)\n/// `.blur(radius: 5)`\n"
        self.assertEqual(["blur"], primitives(text))

    def test_every_primitive_is_found(self):
        for source, primitive in [
            ("view.blur(radius: 3, opaque: true)", "blur"),
            ("if on { self } else { blur(radius: 3) }", "blur"),
            ("Color.clear.glassEffect(.clear, in: shape)", "glass"),
            ("shape.fill(.ultraThinMaterial)", "glass"),
            (".shadow(color: .black, radius: 4)", "shadow"),
            ("layer.shadowRadius = 4", "shadow"),
            (".layerEffect(shader, maxSampleOffset: .zero)", "shader"),
            ("let layer = CAMetalLayer()", "shader"),
            ("content.visualEffect { effect, _ in effect }", "visual effect"),
            (".drawingGroup()", "offscreen layer"),
            (".mask {", "mask"),
            ("    .mask(Capsule())", "mask"),
            ("TimelineView(.animation) { _ in", "clock"),
            ("CADisplayLink(target: self, selector: #selector(tick))", "clock"),
            ("withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) {", "endless animation"),
            ("tilt.repeatCount = .infinity", "endless animation"),
            (".phaseAnimator([0, 1]) { view, phase in", "endless animation"),
        ]:
            with self.subTest(source):
                self.assertEqual([primitive], primitives(source + "\n"))

    def test_what_costs_nothing_is_not_found(self):
        for source in [
            "ring.blur(key)", "view.softBlur(radius: 3)", "view.softShadow(color: .black, radius: 3)", "buttons |= button.mask",
            "if pressed == PSButton.share.mask {", "offersMaterialYou ? [materialYouRow] : []", "private var link: CADisplayLink?",
            ".keyframeAnimator(initialValue: 1.0, trigger: pops) { view, scale in",
        ]:
            with self.subTest(source):
                self.assertEqual([], primitives(source + "\n"))

    def test_new_grown_shrunk_and_gone_effects_are_problems(self):
        found = {("New.swift", "blur"): [3], ("Same.swift", "blur"): [1, 2], ("More.swift", "glass"): [1, 9], ("Less.swift", "glass"): [4]}
        ledger = {("Same.swift", "blur"): 2, ("More.swift", "glass"): 1, ("Less.swift", "glass"): 2, ("Gone.swift", "shadow"): 1}
        problems = effects.compare(found, ledger)
        self.assertEqual(["Gone.swift", "Less.swift", "More.swift", "New.swift"], sorted(problem.split(":")[0] for problem in problems))

    def test_a_line_needs_a_decision_and_a_reason(self):
        with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as file:
            file.write("# note\nA.swift | blur | 1 | off: LightLook\nB.swift | blur | 1 | maybe: later\nC.swift | blur | 1 | off:\nD.swift | blur\n")
        entries, errors = effects.read_ledger(file.name)
        os.unlink(file.name)
        self.assertEqual(3, len(errors))
        self.assertEqual(1, entries["A.swift", "blur"])


if __name__ == "__main__":
    unittest.main()
