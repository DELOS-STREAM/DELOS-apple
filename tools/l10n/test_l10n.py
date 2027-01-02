import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_usage  # noqa: E402
import import_android  # noqa: E402


class ConvertTextTest(unittest.TestCase):
    def test_placeholders_become_apple_format(self):
        self.assertEqual(import_android.convert_text("Hi, %1$s"), "Hi, %1$@")
        self.assertEqual(import_android.convert_text("%s of %d"), "%@ of %d")
        self.assertEqual(import_android.convert_text("%1$.1f GB, %2$d%%"), "%1$.1f GB, %2$d%%")

    def test_android_escapes_are_resolved(self):
        self.assertEqual(import_android.convert_text(r"Don\'t \"quote\"\nnext"), "Don't \"quote\"\nnext")
        self.assertEqual(import_android.convert_text(r"\@home \?"), "@home ?")

    def test_android_unicode_escapes_are_resolved(self):
        self.assertEqual(import_android.convert_text(r"Let\u2019s pair\u2026"), "Let’s pair…")

    def test_surrounding_quotes_keep_the_spaces(self):
        self.assertEqual(import_android.convert_text('"  padded "'), "  padded ")


class ReadElementsTest(unittest.TestCase):
    def test_a_string_array_gives_one_name_per_item(self):
        root = import_android.ET.fromstring(
            '<resources><string name="s">One</string>'
            '<string-array name="lines"><item>Hi %1$s</item><item>Bye</item></string-array></resources>')
        self.assertEqual(import_android.read_elements(root, translated=False),
                         {"s": "One", "lines_0": "Hi %1$@", "lines_1": "Bye"})

    def test_untranslatable_names_are_skipped_in_translations_only(self):
        root = import_android.ET.fromstring('<resources><string name="n" translatable="false">X</string></resources>')
        self.assertEqual(import_android.read_elements(root, translated=False), {"n": "X"})
        self.assertEqual(import_android.read_elements(root, translated=True), {})


class PluralTest(unittest.TestCase):
    def test_a_plural_with_its_number_is_a_variation(self):
        entry = import_android.plural({"one": "%d day ago", "other": "%d days ago"})
        self.assertEqual(entry["variations"]["plural"]["other"]["stringUnit"]["value"], "%d days ago")

    def test_a_plural_whose_quantity_is_the_second_argument_swaps_its_placeholders(self):
        self.assertEqual(import_android.swap_quantity({"other": "%1$d of %2$d covers"}), {"other": "%2$d of %1$d covers"})
        self.assertEqual(import_android.swap_quantity({"one": "%1$@ has %2$d cover"}), {"one": "%2$@ has %1$d cover"})

    def test_a_plural_without_its_number_picks_its_form_by_a_substitution(self):
        entry = import_android.plural({"one": "hour", "other": "hours"})
        self.assertEqual(entry["stringUnit"]["value"], "%#@count@")
        substitution = entry["substitutions"]["count"]
        self.assertEqual((substitution["argNum"], substitution["formatSpecifier"]), (1, "d"))
        self.assertEqual(substitution["variations"]["plural"]["one"]["stringUnit"]["value"], "hour")


    def test_a_plural_with_a_text_shows_it_as_the_second_argument(self):
        entry = import_android.plural({"one": "%1$@ Hour", "other": "%1$@ Hours"})
        substitution = entry["substitutions"]["count"]
        self.assertEqual(substitution["variations"]["plural"]["other"]["stringUnit"]["value"], "%2$@ Hours")

    def test_an_unnumbered_text_is_numbered_after_the_count(self):
        entry = import_android.plural({"one": "%@ rating", "other": "%@ ratings"})
        substitution = entry["substitutions"]["count"]
        self.assertEqual(substitution["variations"]["plural"]["other"]["stringUnit"]["value"], "%2$@ ratings")


class CheckUsageTest(unittest.TestCase):
    catalog = {"strings": {
        "full": {"localizations": {language: {} for language in check_usage.LANGUAGES}},
        "partial": {"localizations": {"en": {}}},
    }}

    def test_a_complete_name_passes(self):
        self.assertEqual(check_usage.problems({"full": "a.swift:1"}, self.catalog), [])

    def test_a_missing_name_and_a_missing_language_are_reported(self):
        found = check_usage.problems({"absent": "a.swift:1", "partial": "b.swift:2"}, self.catalog)
        self.assertEqual(len(found), 2)
        self.assertIn("'absent' is not in the catalog", found[0])
        self.assertIn("'partial' has no", found[1])

    def test_plurals_read_with_lplural_count_as_used(self):
        names, _ = check_usage.scan({"a.swift": 'let t = LPlural("a", 1) + L("b") + XL("c") // L("d")\n'})
        self.assertEqual(sorted(names), ["a", "b"])

    def test_both_sides_of_a_conditional_count_but_not_its_condition(self):
        names, _ = check_usage.scan({"a.swift": 'L(mode == "off" ? "x_off" : saved ? "x_saved" : "x_shot")\n'})
        self.assertEqual(sorted(names), ["x_off", "x_saved", "x_shot"])

    def test_a_helper_that_passes_its_parameter_to_a_lookup_counts(self):
        # The stream menu's screenshot button: word("stream_menu_screenshot") reached the screen as its raw name
        source = ('private func word(_ key: String, visible: Bool) -> some View {\n    Text(L(key))\n}\n'
                  'func row(_ id: String, title: String) -> Row { Row(id: id, label: tr(title)) }\n'
                  'private func tr(_ key: String) -> String { L(key) }\n'
                  'let a = word("shot", visible: true)\nlet b = row("not_a_name", title: "row_title")\n')
        names, _ = check_usage.scan({"a.swift": source})
        self.assertEqual(names, {"shot": "a.swift:6", "row_title": "a.swift:7"})

    def test_an_interpolated_name_must_match_a_catalog_entry(self):
        _, templates = check_usage.scan({"a.swift": 'L("mode_\\(m.rawValue)_title")\n'})
        catalog = {"strings": {"mode_fit_title": {}}}
        self.assertEqual(check_usage.unmatched(templates, catalog), [])
        self.assertEqual(len(check_usage.unmatched(templates, {"strings": {"mode_fit": {}}})), 1)

    def test_a_catalog_entry_that_no_list_names_is_reported(self):
        found = check_usage.unlisted({"strings": {"listed": {}, "by_hand": {}}}, {"listed"})
        self.assertEqual(len(found), 1)
        self.assertIn("'by_hand'", found[0])

    def test_an_entry_without_every_language_is_reported_even_when_unused(self):
        found = check_usage.incomplete(self.catalog, "x.xcstrings")
        self.assertEqual(found, ["x.xcstrings: 'partial' has no " + ", ".join(sorted(check_usage.LANGUAGES - {"en"})) + " text"])

    def test_a_text_naming_android_is_reported_in_plurals_too(self):
        unit = lambda text: {"stringUnit": {"state": "translated", "value": text}}
        catalog = {"strings": {
            "neutral": {"localizations": {"en": unit("The decoder returns frames")}},
            "codec": {"localizations": {"cs": unit("Zpětná volání MediaCodec")}},
            "plural": {"localizations": {"en": {"variations": {"plural": {"one": unit("%d Snapdragon"), "other": unit("%d GPUs")}}}}},
        }}
        found = check_usage.android_only(catalog, "x.xcstrings")
        self.assertEqual(len(found), 2)
        self.assertIn("'codec' (cs) names MediaCodec", found[0])
        self.assertIn("'plural' (en) names Snapdragon", found[1])

    def test_the_catalogs_are_complete_and_platform_neutral(self):
        for file in (check_usage.CATALOG, check_usage.INFO_PLIST):
            catalog = check_usage.json.loads(file.read_text(encoding="utf-8"))
            self.assertEqual(check_usage.incomplete(catalog, file.name), [])
            self.assertEqual(check_usage.android_only(catalog, file.name), [])


class PermissionTest(unittest.TestCase):
    def test_the_local_network_prompt_names_the_consoles_and_is_one_text(self):
        # The build setting is the text without a catalog entry; the two must not drift apart
        key = "NSLocalNetworkUsageDescription"
        config = (check_usage.ROOT / "Config/Shared.xcconfig").read_text(encoding="utf-8")
        built = next(line.split("=", 1)[1].strip() for line in config.splitlines() if line.startswith(f"INFOPLIST_KEY_{key}"))
        texts = check_usage.json.loads(check_usage.INFO_PLIST.read_text(encoding="utf-8"))["strings"][key]["localizations"]
        self.assertEqual(texts["en"]["stringUnit"]["value"], built)
        console = {"en": "console", "cs": "konzol", "de": "Konsole", "es": "consola", "fr": "console", "ja": "ゲーム機", "ko": "콘솔",
                   "pt-BR": "console", "uk": "консол", "zh-Hans": "主机"}
        for language, word in console.items():
            self.assertIn(word, texts[language]["stringUnit"]["value"])


class ObsoleteKeyTest(unittest.TestCase):
    def test_a_name_android_no_longer_has_keeps_its_catalog_entry(self):
        import tempfile
        with tempfile.TemporaryDirectory() as android:
            values = Path(android) / import_android.RES / "values"
            values.mkdir(parents=True)
            (values / "strings.xml").write_text('<resources><string name="kept">Kept</string></resources>')
            entry = {"extractionState": "manual", "localizations": {"en": import_android.unit("Gone on Android")}}
            catalog, problems = import_android.build(Path(android), ["kept", "renamed"], current={"strings": {"renamed": entry}})
        self.assertEqual(catalog["strings"]["renamed"], entry)
        self.assertEqual(catalog["strings"]["kept"]["localizations"]["en"], import_android.unit("Kept"))
        self.assertIn("renamed: not in Android's resources, kept from the catalog", problems)

    def test_a_name_in_neither_fails(self):
        import tempfile
        with tempfile.TemporaryDirectory() as android:
            (Path(android) / import_android.RES / "values").mkdir(parents=True)
            with self.assertRaises(SystemExit):
                import_android.build(Path(android), ["missing"], current={"strings": {}})


class AppleOnlyTest(unittest.TestCase):
    def test_platform_strings_are_merged_in_all_languages(self):
        texts = {language: f"Native {language}" for language in import_android.LANGUAGES.values()}
        strings = {"imported": {"localizations": {}}}
        import_android.merge_apple_only(strings, {"apple_key": texts})
        self.assertIn("imported", strings)
        for language, text in texts.items():
            self.assertEqual(strings["apple_key"]["localizations"][language], import_android.unit(text))

    def test_incomplete_platform_translation_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "all ten languages"):
            import_android.merge_apple_only({}, {"apple_key": {"en": "Native"}})

    def test_platform_strings_cannot_silently_override_imported_keys(self):
        texts = {language: "Native" for language in import_android.LANGUAGES.values()}
        with self.assertRaisesRegex(ValueError, "also imported"):
            import_android.merge_apple_only({"same": {}}, {"same": texts})


if __name__ == "__main__":
    unittest.main()
