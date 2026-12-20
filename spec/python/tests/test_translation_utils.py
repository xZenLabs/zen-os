# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

import io
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import mock_open, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "tools"))
import translation_utils


class TranslationUtilsTest(unittest.TestCase):
    def test_google_api_key_reads_env_file_without_overriding_environment(self):
        with patch.dict(os.environ, {}, clear=True), \
                patch("builtins.open", mock_open(read_data='GOOGLE_TRANSLATE_API_KEY="file-key"\n')):
            self.assertEqual("file-key", translation_utils.google_api_key())
        with patch.dict(os.environ, {"GOOGLE_TRANSLATE_API_KEY": "environment-key"}):
            self.assertEqual("environment-key", translation_utils.google_api_key())

    def test_google_cloud_translation_batches_and_restores_placeholders(self):
        response = io.BytesIO(json.dumps({
            "data": {"translations": [
                {"translatedText": "⟪ZENFMT0⟫ Std."},
                {"translatedText": "Hallo"},
            ]},
        }).encode())
        with patch.dict(os.environ, {"GOOGLE_TRANSLATE_API_KEY": "test-key"}), \
                patch("urllib.request.urlopen", return_value=response) as urlopen:
            self.assertEqual(
                {"%1h": "%1 Std.", "Hello": "Hallo"},
                translation_utils.translate_strings("de", ["%1h", "Hello"]),
            )

        request = urlopen.call_args.args[0]
        self.assertEqual(translation_utils.GOOGLE_TRANSLATE_URL, request.full_url)
        self.assertEqual("test-key", request.get_header("X-goog-api-key"))
        self.assertEqual(["⟪ZENFMT0⟫h", "Hello"], json.loads(request.data)["q"])

    def test_placeholder_markers_survive_mangled_brackets_but_not_loss_or_duplication(self):
        restore = translation_utils._restore_format_tokens
        self.assertEqual("Hẹn gặp lại bạn tại %1", restore("Hẹn gặp lại bạn tại \ufffdZENFMT0⟫", ["%1"]))
        self.assertEqual("%2, %1", restore("ZENFMT1, ⟪ZENFMT0\ufffd", ["%1", "%2"]))
        self.assertEqual("Hallo", restore("Hallo", []))
        for damaged in ("Hallo", "⟪ZENFMT0⟫ ⟪ZENFMT0⟫", "⟪ZENFMT0⟫ ⟪ZENFMT1⟫", "⟪ZENFMT1⟫"):
            self.assertIsNone(restore(damaged, ["%1"]))

    def test_sync_leaves_only_entries_with_broken_placeholders_untranslated(self):
        def respond(request, timeout=None):
            # Loses the marker in one string, as Google does for some languages.
            return io.BytesIO(json.dumps({"data": {"translations": [
                {"translatedText": "x" if "streak" in text else text.upper()}
                for text in json.loads(request.data)["q"]
            ]}}).encode())

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for locale in ("en", "vi", "zh_CN"):
                (root / f"{locale}.po").write_text(f'msgid ""\nmsgstr ""\n"Language: {locale}\\n"\n', encoding="utf-8")
            sources = {msgid: [("wrapped.lua", 1, "", "label")] for msgid in ("%1 day streak", "See you in %1")}
            with patch.object(translation_utils, "LOCALES_DIR", str(root)), \
                    patch.dict(os.environ, {"GOOGLE_TRANSLATE_API_KEY": "test-key"}), \
                    patch("urllib.request.urlopen", side_effect=respond) as urlopen, \
                    patch("sys.stdout", new=io.StringIO()), patch("sys.stderr", new=io.StringIO()), \
                    self.assertRaisesRegex(RuntimeError, r"2 entries.*by hand.*\[vi\] '%1 day streak'"):
                translation_utils.sync_catalogs(["en.po", "vi.po", "zh_CN.po"], sources)
            # Two requests per locale (text, then the html retry), and the later locale still ran.
            self.assertEqual(4, urlopen.call_count)
            for locale in ("vi", "zh_CN"):
                self.assertEqual({"%1 day streak": "", "See you in %1": "SEE YOU IN %1"},
                    translation_utils.parse_po(str(root / f"{locale}.po")))

    def test_sync_reports_broken_placeholders_alongside_a_later_request_failure(self):
        def respond(request, timeout=None):
            body = json.loads(request.data)
            if body["target"] == "zh-CN":
                raise OSError("offline")
            return io.BytesIO(json.dumps({"data": {"translations": [{"translatedText": "x"}]}}).encode())

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for locale in ("vi", "zh_CN"):
                (root / f"{locale}.po").write_text(f'msgid ""\nmsgstr ""\n"Language: {locale}\\n"\n', encoding="utf-8")
            with patch.object(translation_utils, "LOCALES_DIR", str(root)), \
                    patch.dict(os.environ, {"GOOGLE_TRANSLATE_API_KEY": "test-key"}), \
                    patch("urllib.request.urlopen", side_effect=respond), patch("time.sleep"), \
                    patch("sys.stdout", new=io.StringIO()), patch("sys.stderr", new=io.StringIO()), \
                    self.assertRaisesRegex(RuntimeError, r"rerun --sync\. .*offline\. Also, .*by hand: \[vi\] '%1 day streak'$"):
                translation_utils.sync_catalogs(
                    ["vi.po", "zh_CN.po"], {"%1 day streak": [("wrapped.lua", 1, "", "label")]})

    def test_html_restore_rejects_placeholders_repeated_outside_notranslate_spans(self):
        restore = translation_utils._restore_format_tokens_html
        span = '<span translate="no">%s</span>'
        self.assertEqual("%2 & %1", restore(f"{span % '%2'} &amp; {span % '%1'}", "%1 & %2"))
        for damaged in (f"{span % '%1'} %1", f"{span % '%1'} %2", f"{span % '%1'} &#37;1"):
            self.assertEqual("", restore(damaged, "%1"))

    def test_dropped_placeholder_marker_retries_with_notranslate_spans(self):
        def respond(*texts):
            return io.BytesIO(json.dumps({"data": {"translations": [{"translatedText": t} for t in texts]}}).encode())

        span = '<span translate="no">%s</span>'
        responses = [
            respond("平均で⟪ZENFMT1⟫", "ボタン"),
            respond(f"{span % '%1'}、{span % '%2'} &amp;", "失われた"),
        ]
        with patch.dict(os.environ, {"GOOGLE_TRANSLATE_API_KEY": "test-key"}), \
                patch("urllib.request.urlopen", side_effect=responses) as urlopen, \
                patch("sys.stderr", new_callable=io.StringIO) as stderr:
            self.assertEqual(
                {"%1 at %2 &": "%1、%2 &", "Button %1": ""},
                translation_utils.translate_strings("ja", ["%1 at %2 &", "Button %1"]),
            )

        retry = json.loads(urlopen.call_args.args[0].data)
        self.assertEqual("html", retry["format"])
        self.assertEqual([f"{span % '%1'} at {span % '%2'} &amp;", f"Button {span % '%1'}"], retry["q"])
        self.assertIn("'Button %1'", stderr.getvalue())
        self.assertEqual("+⟪ZENFMT0⟫ % in ⟪ZENFMT1⟫", translation_utils._protect_format_tokens("+%1 % in %2")[0])

    def test_extraction_ignores_comments_and_supports_gettext_aliases(self):
        with tempfile.TemporaryDirectory() as tmp:
            lua_path = Path(tmp) / "menu.lua"
            lua_path.write_text(
                '-- _("Dead")\nlocal live = _("Live")\n'
                '--[[ gettext("Also dead") ]]\n'
                'local labels = { gettext("First name"), __("p.") }\n',
                encoding="utf-8",
            )

            self.assertEqual(
                ["Live", "First name", "p."],
                [msgid for msgid, _line, _context, _kind in translation_utils.extract_from_file(str(lua_path))],
            )
            self.assertEqual(("⟪ZENFMT0⟫h", ["%1"]), translation_utils._protect_format_tokens("%1h"))
            self.assertEqual("zh-TW", translation_utils.GOOGLE_LOCALES["zh_HK"])
            self.assertEqual("zh-TW", translation_utils.GOOGLE_LOCALES["zh_MO"])

    def test_context_comments_are_complete_and_idempotent(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            lua_path = root / "menu.lua"
            lua_path.write_text(
                'local items = {\n    text = _("Open"),\n    cancel = _("Cancel"),\n'
                '    other_cancel = _("Cancel"),\n}\n',
                encoding="utf-8",
            )
            sources = {}
            for msgid, line, context, kind in translation_utils.extract_from_file(str(lua_path)):
                sources.setdefault(msgid, []).append((lua_path.name, line, context, kind))

            po_path = root / "fr.po"
            po_path.write_text(
                'msgid ""\nmsgstr ""\n"Language: fr\\n"\n\n'
                'msgid ""\n"Can"\n"cel"\n'
                'msgstr ""\n"Annu"\n"ler"\n',
                encoding="utf-8",
            )
            existing = translation_utils.parse_po(str(po_path))
            self.assertEqual({"Cancel": "Annuler"}, existing)
            translation_utils.rewrite_po(
                str(po_path), existing, sources,
                [], remove_dead=False, alphabetize=True,
            )
            first = po_path.read_text(encoding="utf-8")

            self.assertIn("#. Type: button", first)
            self.assertIn('#. Context: text = _("Open"), cancel = _("Cancel"),', first)
            self.assertIn("#: menu.lua:3 menu.lua:4", first)
            self.assertIn('msgstr "Annuler"', first)

            translation_utils.rewrite_po(
                str(po_path), translation_utils.parse_po(str(po_path)), sources,
                [], remove_dead=False, alphabetize=True,
            )
            self.assertEqual(first, po_path.read_text(encoding="utf-8"))

            escaped = 'Annuler "maintenant" à C:\\books\nNext\titem\r'
            self.assertEqual(
                escaped,
                translation_utils.parse_po_text(
                    translation_utils.format_entry("Cancel", escaped)
                )["Cancel"],
            )

    def test_type_labels_prioritize_specific_uses(self):
        back = [("modules/interface/app_launcher.lua", 1, "Button label in the Launcher panel.", "button")]
        settings = [
            ("modules/interface/app_launcher/native_menu.lua", 1, "Menu entry in the Launcher menu selector.", "menu"),
            ("modules/settings/page.lua", 2, "Title in the Zen Settings menu.", "title"),
        ]
        self.assertTrue(translation_utils.format_entry("Back", sources=back).startswith("#. Type: button\n"))
        settings_entry = translation_utils.format_entry("Settings", sources=settings)
        self.assertTrue(settings_entry.startswith("#. Type: title\n"))
        self.assertIn('#. Context: Title in the Zen Settings menu. Menu entry in the Launcher menu selector.', settings_entry)
        self.assertEqual("setting", translation_utils.translation_type(
            "modules/settings/reader_settings.lua", 'text = _("Show clock")', "", "Show clock",
        ))
        self.assertEqual("description", translation_utils.translation_type(
            "quickstart.lua", 'description = _("Choose a layout")', "", "Choose a layout",
        ))
        self.assertEqual("unit", translation_utils.translation_type("stats.lua", '_(" days")', "", " days"))
        self.assertEqual("format", translation_utils.translation_type("date.lua", '_("%1, %2")', "", "%1, %2"))
        self.assertEqual("message", translation_utils.translation_type(
            "library.lua", 'return _("No books found")', "", "No books found",
        ))

    def test_translator_notes_explain_meaning_without_changing_extraction(self):
        with tempfile.TemporaryDirectory() as tmp:
            lua_path = Path(tmp) / "about_settings.lua"
            note = "Settings menu showing total device storage and storage usage details."
            lua_path.write_text(
                f'-- Translators: {note}\ntext = _("Storage")\ntext = _("Device")\n',
                encoding="utf-8",
            )
            entries = translation_utils.extract_from_file(str(lua_path))
            self.assertEqual(("Storage", 2, note, "setting"), entries[0])
            self.assertIn('text = _("Device")', entries[1][2])
            self.assertFalse(translation_utils.is_human_context(entries[1][2]))
            self.assertEqual("Device", entries[1][0])

    def test_device_and_reading_goal_contexts_describe_actual_uses(self):
        root = Path(translation_utils.ROOT_DIR)
        device = {item[0]: item[2] for item in translation_utils.extract_from_file(
            str(root / "modules/settings/sections/about_settings.lua"),
        )}
        goals = {item[0]: item[2] for item in translation_utils.extract_from_file(
            str(root / "common/books/reading_goals.lua"),
        )}
        self.assertIn("total device storage", device["Storage"])
        self.assertIn("remaining, used, and total", device["Storage"])
        self.assertIn("pages read, books finished, or reading minutes per year", goals["Yearly"])

    def test_shared_contexts_are_deduplicated_and_bounded(self):
        sources = [(path, i, context, "label") for i, (path, context) in enumerate([
            ("app_launcher.lua", "Label in the Launcher panel."),
            ("app_launcher.lua", "Label in the Launcher panel."),
            ("reader_footer.lua", "Label in the reading screen."),
            ("context_menu.lua", "Label in the book library."),
            ("quickstart_pages.lua", "Label in the setup guide."),
        ], start=1)]
        entry = translation_utils.format_entry("Shared", sources=sources)
        self.assertEqual(1, entry.count("Label in the Launcher panel."))
        self.assertIn("Label in the reading screen.", entry)
        self.assertIn("Label in the book library.", entry)
        self.assertIn("Also used elsewhere in ZenOS.", entry)
        self.assertNotIn("Label in the setup guide.", entry)

    def test_translator_note_takes_priority_over_code_context(self):
        path = "modules/settings/sections/about_settings.lua"
        note = "Settings menu showing total device storage and storage usage details."
        sources = [
            (path, 1, 'title = _("Storage")', "title"),
            (path, 2, note, "setting"),
        ]
        entry = translation_utils.format_entry("Storage", sources=sources)
        self.assertIn("#. Context: " + note, entry)
        self.assertNotIn('title = _("Storage")', entry)

    def test_rewrite_preserves_human_context_for_multiline_msgids_and_refreshes_refs(self):
        with tempfile.TemporaryDirectory() as tmp:
            po_path = Path(tmp) / "hu.po"
            note = "Settings menu showing total device storage and storage usage details."
            po_path.write_text(
                'msgid ""\nmsgstr ""\n"Language: hu\\n"\n\n'
                f'#. Context: {note}\n#: old.lua:1\n'
                'msgid ""\n"Sto"\n"rage"\nmsgstr "Tárhely"\n',
                encoding="utf-8",
            )
            sources = {"Storage": [("about_settings.lua", 76, "A different source note.", "setting")]}
            translation_utils.rewrite_po(
                str(po_path), translation_utils.parse_po(str(po_path)), sources,
                [], remove_dead=False, alphabetize=True,
            )
            first = po_path.read_text(encoding="utf-8")
            self.assertIn("#. Context: " + note, first)
            self.assertIn("#: about_settings.lua:76", first)
            self.assertNotIn("A different source note.", first)
            self.assertNotIn("old.lua:1", first)
            self.assertEqual({"Storage": "Tárhely"}, translation_utils.parse_po(str(po_path)))
            sources["Storage"][0] = ("about_settings.lua", 100, 'text = _("Storage")', "setting")
            translation_utils.rewrite_po(
                str(po_path), translation_utils.parse_po(str(po_path)), sources,
                [], remove_dead=False,
            )
            self.assertEqual({"Storage": note}, translation_utils.read_po_contexts(str(po_path)))
            self.assertIn("#: about_settings.lua:100", po_path.read_text(encoding="utf-8"))

    def test_missing_blank_and_legacy_contexts_use_current_code(self):
        with tempfile.TemporaryDirectory() as tmp:
            po_path = Path(tmp) / "hu.po"
            po_path.write_text(
                'msgid ""\nmsgstr ""\n"Language: hu\\n"\n\n'
                '#. Context: text = _("Legacy")\nmsgid "Legacy"\nmsgstr "Régi"\n\n'
                '#. Context:    \nmsgid "Blank"\nmsgstr "Üres"\n\n'
                'msgid "Missing"\nmsgstr "Hiányzó"\n',
                encoding="utf-8",
            )
            self.assertEqual({}, translation_utils.read_po_contexts(str(po_path)))
            self.assertEqual({}, translation_utils.read_po_contexts(str(Path(tmp) / "en.po")))
            sources = {name: [("new.lua", 20, f'return _("{name}")', "label")]
                       for name in ("Legacy", "Blank", "Missing")}
            translation_utils.rewrite_po(
                str(po_path), translation_utils.parse_po(str(po_path)), sources,
                [], remove_dead=False,
            )
            content = po_path.read_text(encoding="utf-8")
            for name in sources:
                self.assertIn(f'#. Context: return _("{name}")', content)
            self.assertNotIn('Context: text = _("Legacy")', content)

    def test_locale_reuses_english_context_when_appending_entries(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            note = "Settings and Home label for yearly reading goals."
            (root / "en.po").write_text(
                'msgid ""\nmsgstr ""\n"Language: en\\n"\n\n'
                + translation_utils.format_entry("Yearly", "Yearly", context=note),
                encoding="utf-8",
            )
            po_path = root / "hu.po"
            po_path.write_text('msgid ""\nmsgstr ""\n"Language: hu\\n"\n', encoding="utf-8")
            sources = {"Yearly": [("reading_goals.lua", 28, 'text = _("Yearly")', "label")]}
            with patch("sys.stdout", new=io.StringIO()):
                translation_utils.write_updated_po(str(po_path), {}, ["Yearly"], sources)
            self.assertEqual({"Yearly": note}, translation_utils.read_po_contexts(str(po_path)))
            self.assertEqual({"Yearly": ""}, translation_utils.parse_po(str(po_path)))
            self.assertIn("#: reading_goals.lua:28", po_path.read_text(encoding="utf-8"))

    def test_sync_preserves_descriptions_and_inherits_english_context_with_fresh_refs(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            english_note = "Settings menu showing total device storage."
            local_note = "A készülék beállításaiban megjelenő tárhelykapacitás."
            yearly_note = "Settings label for pages, books, or reading time per year."
            for locale, storage, yearly in (("en", "Storage", "Yearly"), ("hu", "Tárhely", "Éves")):
                (root / f"{locale}.po").write_text(
                    f'msgid ""\nmsgstr ""\n"Language: {locale}\\n"\n\n'
                    + translation_utils.format_entry("Storage", storage,
                        context=english_note if locale == "en" else local_note) + "\n"
                    + translation_utils.format_entry("Yearly", yearly,
                        context=yearly_note if locale == "en" else 'text = _("Yearly")') + "\n"
                    + translation_utils.format_entry("Dead", "Dead", context="Old description."),
                    encoding="utf-8",
                )
            sources = {
                "Storage": [("about_settings.lua", 90, 'text = _("Storage")', "setting")],
                "Yearly": [("reading_goals.lua", 40, 'text = _("Yearly")', "label")],
                "New": [("menu.lua", 50, 'text = _("New")', "menu")],
            }
            with patch.object(translation_utils, "LOCALES_DIR", str(root)), \
                    patch.object(translation_utils, "translate_strings",
                        side_effect=lambda locale, labels: {label: label if locale == "en" else "Új" for label in labels}), \
                    patch("sys.stdout", new=io.StringIO()):
                translation_utils.sync_catalogs(["hu.po", "en.po"], sources)
            for locale, note in (("en", english_note), ("hu", local_note)):
                path = root / f"{locale}.po"
                self.assertEqual({"Storage": note, "Yearly": yearly_note},
                    translation_utils.read_po_contexts(str(path)))
                content = path.read_text(encoding="utf-8")
                self.assertIn("#: about_settings.lua:90", content)
                self.assertIn("#: reading_goals.lua:40", content)
                self.assertIn('#. Context: text = _("New")', content)
                self.assertNotIn('msgid "Dead"', content)
            self.assertEqual({"Storage": "Tárhely", "Yearly": "Éves", "New": "Új"},
                translation_utils.parse_po(str(root / "hu.po")))

    def test_sync_only_fills_just_the_named_msgids_and_never_overwrites(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            header = 'msgid ""\nmsgstr ""\n"Language: {}\\n"\n\n'
            entry = translation_utils.format_entry
            # Stale refs and a dead entry stay as they are: only the named msgids change.
            catalogs = {
                "en": entry("Alpha", "Alpha") + "\n" + entry("Dead", "Dead", sources=[("old.lua", 1, "", "menu")]),
                "de": entry("Alpha", "Alpha-de", sources=[("old.lua", 1, "", "menu")]) + "\n"
                    + entry("Dead", "") + "\n" + entry("Mid", "") + "\n" + entry("Zulu", "Zulu-de"),
                "fr": entry("Alpha", "Alpha-fr") + "\n" + entry("Mid", "Milieu-fr"),
            }
            for locale, body in catalogs.items():
                (root / f"{locale}.po").write_text(header.format(locale) + body, encoding="utf-8")
            before = {locale: (root / f"{locale}.po").read_text(encoding="utf-8") for locale in catalogs}
            lua = {msgid: [("new.lua", 2, "", "menu")] for msgid in ("Alpha", "Beta", "Mid", "Untouched", "Zulu")}

            def translate(locale, msgids):
                return {msgid: msgid if locale == "en" else f"{msgid}-{locale}" for msgid in msgids}

            out = io.StringIO()
            with patch.object(translation_utils, "LOCALES_DIR", str(root)), \
                    patch.object(translation_utils, "collect_lua_strings", return_value=lua), \
                    patch.object(translation_utils, "translate_strings", side_effect=translate) as translate_mock, \
                    patch.object(sys, "argv", ["translation_utils.py", "--sync", "--only", "Beta", "--only", "Mid"]), \
                    patch("sys.stdout", new=out):
                translation_utils.main()

            self.assertEqual([("de", ["Beta", "Mid"]), ("en", ["Beta", "Mid"]), ("fr", ["Beta"])],
                sorted(call.args for call in translate_mock.call_args_list))
            self.assertEqual({"Alpha": "Alpha-de", "Beta": "Beta-de", "Dead": "", "Mid": "Mid-de", "Zulu": "Zulu-de"},
                translation_utils.parse_po(str(root / "de.po")))
            self.assertEqual({"Alpha": "Alpha-fr", "Beta": "Beta-fr", "Mid": "Milieu-fr"},
                translation_utils.parse_po(str(root / "fr.po")))
            de = (root / "de.po").read_text(encoding="utf-8")
            self.assertLess(de.index('msgid "Alpha"'), de.index('msgid "Beta"'))
            self.assertLess(de.index('msgid "Beta"'), de.index('msgid "Dead"'))
            # Removing the new entry and restoring Mid's empty msgstr gives back the original file.
            added = entry("Beta", "Beta-de", sources=lua["Beta"])
            self.assertEqual(before["de"], de.replace(added + "\n", "", 1).replace('"Mid-de"', '""'))
            self.assertIn("[fr]  filled=1", out.getvalue())

            with patch.object(translation_utils, "LOCALES_DIR", str(root)), \
                    patch.object(translation_utils, "collect_lua_strings", return_value=lua), \
                    patch.object(sys, "argv", ["translation_utils.py", "--sync", "--only", "Nope"]), \
                    patch("sys.stdout", new=io.StringIO()), patch("sys.stderr", new=io.StringIO()), \
                    self.assertRaises(SystemExit):
                translation_utils.main()

    def _rename_catalogs(self, root):
        header = 'msgid ""\nmsgstr ""\n"Language: {}\\n"\n\n'
        entry = translation_utils.format_entry
        catalogs = {
            # New msgid absent: copied in alphabetical place, with the old entry's comments.
            "de": entry("Alpha", "Alpha-de") + "\n" + entry("Controls", "Steuerung", context="Lockdown group.",
                sources=[("global.lua", 9, "", "menu")]) + "\n" + entry("Zulu", "Zulu-de"),
            # New msgid present but empty: filled.
            "fr": entry("Controls", "Commandes") + "\n" + entry("Controls lock", ""),
            # New msgid already translated differently: kept and reported.
            "it": entry("Controls", "Controlli") + "\n" + entry("Controls lock", "Blocco"),
            # Nothing to carry.
            "nl": entry("Controls", "") + "\n" + entry("Other", ""),
            # English mirrors the source: the CLI leaves it to --sync.
            "en": entry("Controls", "Controls"),
        }
        for locale, body in catalogs.items():
            (root / f"{locale}.po").write_text(header.format(locale) + body, encoding="utf-8")

    def test_rename_carries_translations_without_overwriting_or_touching_other_entries(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._rename_catalogs(root)
            untouched = (root / "de.po").read_text(encoding="utf-8")
            results = {locale: translation_utils.rename_msgid(str(root / f"{locale}.po"), "Controls", "Controls lock")
                for locale in ("de", "fr", "it", "nl")}
            self.assertEqual({"de": ("added", ""), "fr": ("carried", ""), "it": ("conflict", "Blocco"),
                "nl": ("untranslated", "")}, results)

            de = (root / "de.po").read_text(encoding="utf-8")
            self.assertEqual({"Alpha": "Alpha-de", "Controls": "Steuerung", "Controls lock": "Steuerung",
                "Zulu": "Zulu-de"}, translation_utils.parse_po(str(root / "de.po")))
            self.assertLess(de.index('msgid "Controls"'), de.index('msgid "Controls lock"'))
            self.assertLess(de.index('msgid "Controls lock"'), de.index('msgid "Zulu"'))
            self.assertEqual(2, de.count("#. Context: Lockdown group."))
            # Only the new entry was added: removing it gives back the original file.
            added = translation_utils.format_entry("Controls lock", "Steuerung", context="Lockdown group.",
                sources=[("global.lua", 9, "", "menu")])
            self.assertEqual(untouched, de.replace(added + "\n", "", 1))

            self.assertEqual({"Controls": "Commandes", "Controls lock": "Commandes"},
                translation_utils.parse_po(str(root / "fr.po")))
            self.assertEqual({"Controls": "Controlli", "Controls lock": "Blocco"},
                translation_utils.parse_po(str(root / "it.po")))
            self.assertEqual({"Controls": "", "Other": ""}, translation_utils.parse_po(str(root / "nl.po")))

            # A second run changes nothing.
            before = {locale: (root / f"{locale}.po").read_text(encoding="utf-8") for locale in ("de", "fr", "it", "nl")}
            self.assertEqual(("same", ""), translation_utils.rename_msgid(str(root / "de.po"), "Controls", "Controls lock"))
            self.assertEqual(("conflict", "Blocco"),
                translation_utils.rename_msgid(str(root / "it.po"), "Controls", "Controls lock"))
            for locale, content in before.items():
                self.assertEqual(content, (root / f"{locale}.po").read_text(encoding="utf-8"))

    def test_rename_cli_reports_conflicts_and_never_translates(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._rename_catalogs(root)
            out, err = io.StringIO(), io.StringIO()
            with patch.object(translation_utils, "LOCALES_DIR", str(root)), \
                    patch.object(translation_utils, "translate_strings", side_effect=AssertionError("no sync")), \
                    patch("urllib.request.urlopen", side_effect=AssertionError("no network")), \
                    patch.object(sys, "argv", ["translation_utils.py", "--rename", "Controls", "Controls lock"]), \
                    patch("sys.stdout", new=out), patch("sys.stderr", new=err), \
                    self.assertRaises(SystemExit) as exit_info:
                translation_utils.main()
            self.assertEqual(1, exit_info.exception.code)
            self.assertIn("[it]  conflict: kept 'Blocco'", err.getvalue())
            self.assertIn("[de]  added", out.getvalue())
            self.assertIn("[fr]  carried", out.getvalue())
            self.assertIn("[en]  skipped", out.getvalue())
            self.assertEqual({"Controls": "Controls"}, translation_utils.parse_po(str(root / "en.po")))

            with patch.object(translation_utils, "LOCALES_DIR", str(root)), \
                    patch.object(sys, "argv", ["translation_utils.py", "--rename", "Controls", "Controls lock",
                        "--locale", "fr"]), \
                    patch("sys.stdout", new=io.StringIO()), \
                    self.assertRaises(SystemExit) as exit_info:
                translation_utils.main()
            self.assertEqual(0, exit_info.exception.code)


if __name__ == "__main__":
    unittest.main()
