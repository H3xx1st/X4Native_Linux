"""Source contract checks; this does not execute the proprietary MD engine."""
from pathlib import Path
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
PACKAGES = [ROOT / "extension"] if (ROOT / "extension").exists() else [
    ROOT / "extensions/x4native", ROOT / "x4mp_linux/extensions/x4native",
    ROOT / "x4mp_windows/extensions/x4native",
]


class ReadinessContract(unittest.TestCase):
    def test_generation_is_the_only_proof_producer(self):
        for package in PACKAGES:
            tree = ET.parse(package / "md/x4native_readiness.xml")
            producers = []
            for cue in tree.findall("./cues/cue"):
                for write in cue.findall(".//set_value"):
                    if write.get("exact") == "true":
                        producers.append(cue)
                        self.assertEqual(write.get("name"), "ReadinessState.$ready")
            self.assertEqual(len(producers), 1)
            self.assertIsNotNone(producers[0].find("./conditions/event_universe_generated"))

    def test_each_actual_load_invalidates_saved_proof_from_a_root_cue(self):
        for package in PACKAGES:
            tree = ET.parse(package / "md/x4native_readiness.xml")
            for event in ("event_game_loaded", "event_game_started"):
                roots = [cue for cue in tree.findall("./cues/cue")
                         if cue.find("./conditions/" + event) is not None]
                self.assertEqual(len(roots), 1, event)
                actions = list(roots[0].find("actions"))
                self.assertEqual(actions[0].tag, "set_value")
                self.assertEqual(actions[0].get("name"), "ReadinessState.$ready")
                self.assertEqual(actions[0].get("exact"), "false")
                self.assertEqual(actions[1].get("name"), "'x4native.readiness_reset'")
                self.assertEqual(roots[0].get("instantiate"), "true")

    def test_query_is_read_only_and_echoes_the_ui_load_token(self):
        for package in PACKAGES:
            tree = ET.parse(package / "md/x4native_readiness.xml")
            queries = [cue for cue in tree.findall("./cues/cue")
                       if cue.find("./conditions/event_ui_triggered") is not None]
            self.assertEqual(len(queries), 1)
            query = queries[0]
            self.assertIsNone(query.find(".//set_value"))
            self.assertEqual(query.find("./conditions/event_ui_triggered").attrib,
                             {"screen": "'X4Native'", "control": "'readiness_query'"})
            self.assertEqual(query.find("./actions/do_if").get("value"),
                             "ReadinessState.$ready? and ReadinessState.$ready")
            replies = query.findall(".//raise_lua_event")
            self.assertEqual([reply.get("param") for reply in replies],
                             ["'%s|ready'.[event.param3]", "'%s|pending'.[event.param3]"])

    def test_listeners_load_before_the_platform_loader_and_copies_match(self):
        for package in PACKAGES:
            files = [file.get("name") for file in ET.parse(package / "ui.xml").findall(".//file")]
            self.assertLess(files.index("ui/x4n_lifecycle.lua"), files.index("ui/x4native.lua"))
        for relative in ("md/x4native_readiness.xml", "ui/x4n_lifecycle.lua"):
            self.assertEqual(len({(package / relative).read_bytes() for package in PACKAGES}), 1)


if __name__ == "__main__":
    unittest.main()
