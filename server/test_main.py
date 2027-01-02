import json
import gzip
import hashlib
import io
import os
import shutil
import tarfile
import tempfile
import subprocess
import sys
import threading
import time
import unittest
from datetime import datetime, timedelta, timezone
from unittest.mock import patch
import urllib.error
import urllib.request

import main
from main import Server, health_payload, merge_records, merge_settings


class MergeRecordsTest(unittest.TestCase):
    def test_keeps_records_missing_from_a_stale_snapshot(self):
        existing = [
            {"id": "a", "updatedAt": "2026-08-27T01:00:00", "value": 1},
            {"id": "b", "updatedAt": "2026-08-27T01:00:00", "value": 2},
        ]
        incoming = [
            {"id": "b", "updatedAt": "2026-08-27T02:00:00", "value": 3},
        ]

        merged = merge_records(existing, incoming)

        self.assertEqual([record["id"] for record in merged], ["a", "b"])
        self.assertEqual(merged[1]["value"], 3)

    def test_newest_update_wins_regardless_of_arrival_order(self):
        newest = {"id": "a", "updatedAt": "2026-08-27T03:00:00", "value": 3}
        stale = {"id": "a", "updatedAt": "2026-08-27T02:00:00", "value": 2}

        self.assertEqual(merge_records([newest], [stale]), [newest])
        self.assertEqual(merge_records([stale], [newest]), [newest])

    def test_tombstone_wins_a_timestamp_tie(self):
        live = {"id": "a", "updatedAt": "2026-08-27T03:00:00"}
        deleted = {
            "id": "a",
            "updatedAt": "2026-08-27T03:00:00",
            "deletedAt": "2026-08-27T03:00:00",
        }

        self.assertEqual(merge_records([live], [deleted]), [deleted])
        self.assertEqual(merge_records([deleted], [live]), [deleted])

    def test_legacy_local_timestamps_merge_with_utc_clients(self):
        with patch.object(main, 'LEGACY_TIMEZONE', '-03:00'):
            current = {'id': 'a', 'updatedAt': '2026-10-17T15:00:00Z', 'content': 'UTC'}
            legacy = {'id': 'a', 'updatedAt': '2026-10-17T12:05:00', 'content': 'legacy edit'}
            merged = main.canonical_payload(merge_records([current], [legacy]))
            self.assertEqual(merged[0]['content'], 'legacy edit')
            self.assertEqual(merged[0]['updatedAt'], '2026-10-17T15:05:00+00:00')
            self.assertEqual(merge_records([legacy], [current]), [legacy])

    def test_ai_chat_copies_union_messages_and_tombstone_wins(self):
        def chat(messages, attachments, updated, deleted=None):
            record = {
                "id": "doc-1",
                "documentId": "doc-1",
                "messages": messages,
                "contextAttachments": attachments,
                "createdAt": "2026-12-12T10:00:00Z",
                "updatedAt": updated,
            }
            if deleted:
                record["deletedAt"] = deleted
            return record

        def message(mid, minute):
            return {
                "id": mid,
                "role": "user",
                "text": mid,
                "createdAt": f"2026-12-12T10:{minute:02d}:00Z",
            }

        phone = chat(
            [message("a", 1), message("c", 3)],
            [{"documentId": "x", "attachedAt": "2026-12-12T10:00:00Z"}],
            "2026-12-12T10:03:00Z",
        )
        tablet = chat(
            [message("a", 1), message("b", 2)],
            [{"documentId": "y", "attachedAt": "2026-12-12T10:01:00Z"}],
            "2026-12-12T10:02:00Z",
        )
        merged = merge_records([phone], [tablet])[0]
        self.assertEqual([m["id"] for m in merged["messages"]], ["a", "b", "c"])
        self.assertEqual(
            [a["documentId"] for a in merged["contextAttachments"]], ["x", "y"]
        )
        tombstone = chat([], [], "2026-12-12T11:00:00Z", "2026-12-12T11:00:00Z")
        self.assertIn("deletedAt", merge_records([merged], [tombstone])[0])
        self.assertIn("deletedAt", merge_records([tombstone], [merged])[0])
        # Recreated after the deletion: its message postdates deletedAt.
        recreated = chat(
            [{"id": "z", "role": "user", "text": "z",
              "createdAt": "2026-12-12T11:30:00Z"}],
            [], "2026-12-12T12:00:00Z",
        )
        revived = merge_records([tombstone], [recreated])[0]
        self.assertNotIn("deletedAt", revived)
        self.assertEqual([m["id"] for m in revived["messages"]], ["z"])

    def test_ai_chat_revived_after_deletion_drops_pre_deletion_content(self):
        # A stale device copy can outrank the tombstone (updatedAt moved
        # for an unrelated reason) while still carrying the deleted
        # conversation. Winning must keep only post-deletion content.
        tombstone = {
            "id": "doc-1", "documentId": "doc-1", "messages": [],
            "contextAttachments": [],
            "createdAt": "2026-12-12T10:00:00Z",
            "updatedAt": "2026-12-12T11:00:00Z",
            "deletedAt": "2026-12-12T11:00:00Z",
        }
        live = {
            "id": "doc-1", "documentId": "doc-1",
            "messages": [
                {"id": "before", "role": "user", "text": "old",
                 "createdAt": "2026-12-12T10:30:00Z"},
                {"id": "at", "role": "user", "text": "edge",
                 "createdAt": "2026-12-12T11:00:00Z"},
                {"id": "after", "role": "user", "text": "new",
                 "createdAt": "2026-12-12T11:30:00Z"},
            ],
            "contextAttachments": [
                {"documentId": "x", "attachedAt": "2026-12-12T10:00:00Z"},
                {"documentId": "y", "attachedAt": "2026-12-12T12:00:00Z"},
            ],
            "createdAt": "2026-12-12T10:00:00Z",
            "updatedAt": "2026-12-12T12:00:00Z",
        }
        for merged in (merge_records([tombstone], [live])[0],
                       merge_records([live], [tombstone])[0]):
            self.assertNotIn("deletedAt", merged)
            self.assertEqual([m["id"] for m in merged["messages"]], ["after"])
            self.assertEqual(
                [a["documentId"] for a in merged["contextAttachments"]], ["y"]
            )
        # The inputs are not mutated by the filtering.
        self.assertEqual(len(live["messages"]), 3)

    def test_rejects_records_without_an_id(self):
        with self.assertRaisesRegex(ValueError, "string id"):
            merge_records([], [{"updatedAt": "2026-08-27T03:00:00"}])


class MergeSettingsTest(unittest.TestCase):
    def test_newer_settings_win_regardless_of_arrival_order(self):
        newer = {"seedColor": 1, "settingsUpdatedAt": "2026-08-27T03:00:00"}
        older = {"seedColor": 2, "settingsUpdatedAt": "2026-08-27T02:00:00"}

        self.assertEqual(merge_settings(older, newer), newer)
        self.assertEqual(merge_settings(newer, older), newer)

    def test_missing_timestamp_falls_back_to_last_writer(self):
        # Neither side stamped: plain last-writer fallback.
        self.assertEqual(merge_settings({"seedColor": 1}, {"seedColor": 2}), {"seedColor": 2})
        # Stamped server settings must not be clobbered by an unstamped client.
        stored = {"seedColor": 1, "settingsUpdatedAt": "2026-08-27T03:00:00"}
        incoming = {"seedColor": 2}
        self.assertEqual(merge_settings(stored, incoming), stored)

    def test_equal_timestamp_keeps_the_stored_copy(self):
        stored = {"seedColor": 1, "settingsUpdatedAt": "2026-08-27T03:00:00"}
        incoming = {"seedColor": 2, "settingsUpdatedAt": "2026-08-27T03:00:00"}

        self.assertEqual(merge_settings(stored, incoming), stored)



class CliRmTombstonesTest(unittest.TestCase):
    """CLI rm tombstones summary/chat too, beating future clocks."""

    def setUp(self):
        self._tmp = tempfile.mkdtemp()
        self._data = main.DATA_DIR
        main.DATA_DIR = self._tmp
        future = "2099-01-01T00:00:00+00:00"
        self.future = future
        docs = [
            {"id": "doc-1", "title": "Livro", "extension": "md",
             "content": "texto", "folderId": "folder-1",
             "createdAt": "2026-12-12T10:00:00Z",
             "updatedAt": "2026-12-12T10:00:00Z"},
            {"id": "doc-2", "title": "Outro", "extension": "md",
             "content": "fica", "folderId": None,
             "createdAt": "2026-12-12T10:00:00Z",
             "updatedAt": "2026-12-12T10:00:00Z"},
        ]
        folders = [{"id": "folder-1", "name": "Pasta", "parentId": None,
                    "createdAt": "2026-12-12T10:00:00Z",
                    "updatedAt": "2026-12-12T10:00:00Z"}]
        # Summary/chat stamped by a device with a fast clock: a plain
        # wall-clock tombstone would lose the merge and resurrect.
        summaries = [
            {"id": "doc-1", "documentId": "doc-1", "text": "resumo",
             "createdAt": "2026-12-12T10:00:00Z", "updatedAt": future},
            {"id": "doc-2", "documentId": "doc-2", "text": "fica",
             "createdAt": "2026-12-12T10:00:00Z",
             "updatedAt": "2026-12-12T10:00:00Z"},
        ]
        chats = [
            {"id": "doc-1", "documentId": "doc-1",
             "messages": [{"id": "m1", "role": "user", "text": "oi",
                           "createdAt": "2026-12-12T10:01:00Z"}],
             "contextAttachments": [{"documentId": "doc-2",
                                     "attachedAt": "2026-12-12T10:00:00Z"}],
             "createdAt": "2026-12-12T10:00:00Z", "updatedAt": future},
        ]
        for name, value in (("documents.json", docs),
                            ("folders.json", folders),
                            ("summaries.json", summaries),
                            ("ai-chats.json", chats),
                            ("bookmarks.json", [])):
            with open(os.path.join(self._tmp, name), "w") as handle:
                json.dump(value, handle)
        self.live_summary = summaries[0]
        self.live_chat = chats[0]

    def tearDown(self):
        main.DATA_DIR = self._data
        shutil.rmtree(self._tmp, ignore_errors=True)

    def _read(self, name):
        with open(os.path.join(self._tmp, name)) as handle:
            return {r["id"]: r for r in json.load(handle)}

    def test_rm_folder_tombstones_summary_and_chat_beating_future_clock(self):
        result = main.cli_operation(
            {"command": "rm", "path": "/Pasta", "recursive": True}
        )
        self.assertEqual(result["deletedSummaries"], 1)
        self.assertEqual(result["deletedChats"], 1)
        summary = self._read("summaries.json")["doc-1"]
        chat = self._read("ai-chats.json")["doc-1"]
        for tombstone, live in ((summary, self.live_summary),
                                (chat, self.live_chat)):
            self.assertTrue(tombstone["deletedAt"])
            self.assertGreater(
                main._record_time(tombstone), main._record_time(live)
            )
            # The tombstone wins the merge against the future-stamped
            # live copy a stale device might push back.
            merged = merge_records([tombstone], [live])[0]
            self.assertIn("deletedAt", merged)
        self.assertEqual(summary["text"], "")
        self.assertEqual(chat["messages"], [])
        self.assertEqual(chat["contextAttachments"], [])
        # The surviving document's summary is untouched.
        self.assertNotIn("deletedAt", self._read("summaries.json")["doc-2"])
        self.assertNotIn("deletedAt", self._read("documents.json")["doc-2"])

class ServerSocketOptionsTest(unittest.TestCase):
    def test_restart_friendly_socket_options(self):
        # Reuse TIME_WAIT addresses, but never distribute requests between
        # an old and new instance sharing the same listening port.
        self.assertTrue(Server.allow_reuse_address)
        self.assertFalse(Server.allow_reuse_port)
        self.assertTrue(Server.daemon_threads)

    def test_ipv6_host_binds_an_ipv6_socket(self):
        # SEPIA_HOST=::1 must actually serve, not just be probed.
        self.assertIs(main._server_class("::1"), main.ServerV6)
        self.assertIs(main._server_class("127.0.0.1"), main.Server)
        try:
            server = main.ServerV6(("::1", 0), main.Handler)
        except OSError:
            self.skipTest("no IPv6 loopback here")
        try:
            self.assertEqual(server.server_address[0], "::1")
        finally:
            server.server_close()


class HeadlessServerTest(unittest.TestCase):
    """The sync API and /healthz must work with no web/ bundle at all."""

    def setUp(self):
        self._tmp = tempfile.mkdtemp()
        self._web = main.WEB_DIR
        self._data = main.DATA_DIR
        # Point WEB_DIR at a directory that has no index.html — the headless
        # case — and DATA_DIR at a throwaway.
        main.WEB_DIR = os.path.join(self._tmp, "web-empty")
        main.DATA_DIR = os.path.join(self._tmp, "data")
        os.makedirs(main.WEB_DIR, exist_ok=True)
        self._server = Server(("127.0.0.1", 0), main.Handler)
        self._port = self._server.server_address[1]
        self._thread = threading.Thread(
            target=self._server.serve_forever, daemon=True
        )
        self._thread.start()

    def tearDown(self):
        self._server.shutdown()
        self._server.server_close()
        self._thread.join(timeout=5)
        main.WEB_DIR = self._web
        main.DATA_DIR = self._data
        shutil.rmtree(self._tmp, ignore_errors=True)

    def _get(self, path):
        with urllib.request.urlopen(
            f"http://127.0.0.1:{self._port}{path}", timeout=5
        ) as response:
            return response.status, response.read()

    def test_healthz_reports_liveness_without_a_web_bundle(self):
        status, body = self._get("/healthz")
        self.assertEqual(status, 200)
        payload = json.loads(body)
        self.assertTrue(payload["ok"])
        self.assertFalse(payload["serves_web"])
        self.assertIn("merge", payload["write_modes"])
        self.assertIn("/api/documents", payload["api"])

    def test_sync_api_still_answers_headless(self):
        status, body = self._get("/api/documents")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body), [])

    def test_summaries_collection_syncs_like_the_others(self):
        status, body = self._get("/api/summaries")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body), [])
        self.assertIn("/api/summaries", health_payload()["api"])

    def test_ai_chats_collection_syncs_like_the_others(self):
        status, body = self._get("/api/ai-chats")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body), [])
        self.assertIn("/api/ai-chats", health_payload()["api"])

    def test_missing_web_file_is_a_plain_404(self):
        with self.assertRaises(urllib.error.HTTPError) as caught:
            self._get("/index.html")
        self.assertEqual(caught.exception.code, 404)
        caught.exception.close()

    def test_health_payload_shape(self):
        payload = health_payload()
        self.assertEqual(payload["service"], "sepia-sync")
        self.assertEqual(payload["api"], sorted(main.API_FILES))

    def test_large_json_responses_support_gzip(self):
        documents = [
            {
                "id": "large",
                "title": "Large",
                "content": "compressible text " * 500,
                "updatedAt": "2026-08-29T00:00:00",
            }
        ]
        os.makedirs(main.DATA_DIR, exist_ok=True)
        with open(
            os.path.join(main.DATA_DIR, "documents.json"),
            "w",
            encoding="utf-8",
        ) as handle:
            json.dump(documents, handle)

        request = urllib.request.Request(
            f"http://127.0.0.1:{self._port}/api/documents",
            headers={"Accept-Encoding": "gzip"},
        )
        with urllib.request.urlopen(request, timeout=5) as response:
            body = response.read()
            self.assertEqual(response.headers["Content-Encoding"], "gzip")
            self.assertIn("Accept-Encoding", response.headers["Vary"])

        self.assertEqual(json.loads(gzip.decompress(body)), main.canonical_payload(documents))



class ServerSelfUpdateTest(unittest.TestCase):
    """Remote self-update: official assets only, verified, reversible."""

    def setUp(self):
        self._tmp = tempfile.mkdtemp()
        self.script = os.path.join(self._tmp, "main.py")
        with open(self.script, "w", encoding="utf-8") as handle:
            handle.write('VERSION = "2.9.0"\n# old server\n')
        self.web = os.path.join(self._tmp, "web")
        os.makedirs(self.web)
        with open(os.path.join(self.web, "index.html"), "w") as handle:
            handle.write("old web")
        self.restarted = []
        self.watchdogs = []
        main._UPDATE_LOCK = threading.Lock()
        # The watchdog refuses to spawn under systemd (INVOCATION_ID);
        # tests opt into that explicitly instead of inheriting whatever
        # environment the suite happens to run in.
        self._env = patch.dict(os.environ)
        self._env.start()
        os.environ.pop("INVOCATION_ID", None)

    def tearDown(self):
        # The fake restart does not exec, so drop the flock a real
        # re-exec would have dropped via O_CLOEXEC.
        main._release_held_update_lock()
        shutil.rmtree(self._tmp, ignore_errors=True)
        main._UPDATE_LOCK = threading.Lock()
        self._env.stop()

    def _assets(self, version="2.10.0", script_body=None, web_files=None):
        script = script_body or f'VERSION = "{version}"\n# new server\n'.encode()
        buffer = io.BytesIO()
        with tarfile.open(fileobj=buffer, mode="w:gz") as bundle:
            for name, content in (web_files or {"index.html": b"new web"}).items():
                info = tarfile.TarInfo(name)
                info.size = len(content)
                bundle.addfile(info, io.BytesIO(content))
        web = buffer.getvalue()
        sums = (
            f"{hashlib.sha256(script).hexdigest()}  sepia-{version}-server.py\n"
            f"{hashlib.sha256(web).hexdigest()}  sepia-{version}-web.tar.gz\n"
        ).encode()
        return {
            f"sepia-{version}-server.py": script,
            f"sepia-{version}-web.tar.gz": web,
            "SHA256SUMS.txt": sums,
        }

    def _fetch(self, assets, version="2.10.0"):
        def fetch(url, max_bytes):
            # The URL is built by the server and always points at the
            # official repository; the client never supplies one.
            prefix = (
                "https://github.com/elias001011/sepia-reader/releases/"
                f"download/v{version}/"
            )
            self.assertTrue(url.startswith(prefix), url)
            return assets[url[len(prefix):]]

        return fetch

    def _update(self, assets, **kwargs):
        return main.perform_server_update(
            kwargs.pop("target", "2.10.0"),
            fetch=self._fetch(assets, kwargs.pop("fetch_version", "2.10.0")),
            restart=self.restarted.append,
            spawn_watchdog=lambda backup, marker: self.watchdogs.append(
                (backup, marker)
            ),
            script_path=self.script,
            web_dir=self.web,
            current_version=kwargs.pop("current", "2.9.0"),
            **kwargs,
        )

    def test_successful_update_swaps_script_and_web_with_backup(self):
        result = self._update(self._assets())
        self.assertEqual(result["to"], "2.10.0")
        self.assertTrue(result["web_updated"])
        with open(self.script) as handle:
            self.assertIn('VERSION = "2.10.0"', handle.read())
        with open(os.path.join(self.web, "index.html")) as handle:
            self.assertEqual(handle.read(), "new web")
        backup = self.script + ".bak-2.9.0"
        with open(backup) as handle:
            self.assertIn('VERSION = "2.9.0"', handle.read())
        with open(os.path.join(self.web + ".bak-2.9.0", "index.html")) as handle:
            self.assertEqual(handle.read(), "old web")
        self.assertEqual(self.restarted, [self.script])
        self.assertEqual(len(self.watchdogs), 1)
        with open(self.watchdogs[0][1]) as handle:
            marker = json.load(handle)
        self.assertEqual((marker["from"], marker["to"]), ("2.9.0", "2.10.0"))

    def test_beta_server_updates_to_stable(self):
        # A beta install (3.0.0-beta.1, then beta.2) must be able to
        # self-update to the stable 3.0.0: the running version, the
        # marker's ``from`` and the backup names all carry the suffix.
        for current in ("3.0.0-beta.1", "3.0.0-beta.2"):
            with self.subTest(current=current):
                self.restarted.clear()
                self.watchdogs.clear()
                main._release_held_update_lock()
                main._UPDATE_LOCK = threading.Lock()
                with open(self.script, "w", encoding="utf-8") as handle:
                    handle.write(f'VERSION = "{current}"\n# beta server\n')
                result = self._update(
                    self._assets(version="3.0.0"),
                    target="3.0.0",
                    fetch_version="3.0.0",
                    current=current,
                )
                self.assertEqual((result["from"], result["to"]),
                                 (current, "3.0.0"))
                with open(self.script) as handle:
                    self.assertIn('VERSION = "3.0.0"', handle.read())
                backup = self.script + f".bak-{current}"
                with open(backup) as handle:
                    self.assertIn(f'VERSION = "{current}"', handle.read())
                self.assertTrue(
                    os.path.isdir(os.path.join(self.web + f".bak-{current}"))
                )
                with open(self.watchdogs[0][1]) as handle:
                    marker = json.load(handle)
                self.assertEqual((marker["from"], marker["to"]),
                                 (current, "3.0.0"))
                self.assertTrue(
                    main._valid_update_marker(marker, self.watchdogs[0][1])
                )
                # Reset for the next subTest: old script and web back.
                os.remove(self.watchdogs[0][1])
                with open(os.path.join(self.web, "index.html"), "w") as handle:
                    handle.write("old web")

    def test_prerelease_ordering_and_stable_only_target(self):
        self.assertLess(main._version_tuple("3.0.0-beta.1"),
                        main._version_tuple("3.0.0-beta.2"))
        self.assertLess(main._version_tuple("3.0.0-beta.2"),
                        main._version_tuple("3.0.0-beta.10"))
        self.assertLess(main._version_tuple("3.0.0-beta.10"),
                        main._version_tuple("3.0.0"))
        # The target stays plain stable x.y.z, even from a beta.
        with self.assertRaises(main.CliError):
            self._update(
                self._assets(version="3.0.0"),
                target="3.0.0-beta.2",
                fetch_version="3.0.0",
                current="3.0.0-beta.1",
            )
        self.assertEqual(self.restarted, [])

    def test_beta_backup_siblings_are_recognised(self):
        for name in ("web.bak-3.0.0-beta.1", "web.bak-2.9.0",
                     "web.new-3.0.0-beta.2"):
            os.makedirs(os.path.join(self._tmp, name))
        backups, stagings = main._web_sibling_candidates(self.web)
        self.assertEqual(
            [os.path.basename(path) for _, path in backups],
            ["web.bak-3.0.0-beta.1", "web.bak-2.9.0"],
        )
        self.assertEqual(
            [os.path.basename(path) for _, path in stagings],
            ["web.new-3.0.0-beta.2"],
        )

    def test_checksum_mismatch_changes_nothing(self):
        assets = self._assets()
        assets["sepia-2.10.0-server.py"] = b'VERSION = "2.10.0"\n# tampered\n'
        with self.assertRaisesRegex(main.CliError, "checksum mismatch"):
            self._update(assets)
        with open(self.script) as handle:
            self.assertIn('VERSION = "2.9.0"', handle.read())
        with open(os.path.join(self.web, "index.html")) as handle:
            self.assertEqual(handle.read(), "old web")
        self.assertEqual(self.restarted, [])
        self.assertFalse(os.path.exists(self.script + ".update.json"))

    def test_downgrade_and_same_version_are_refused(self):
        for target in ("2.9.0", "2.8.1"):
            with self.assertRaisesRegex(main.CliError, "not newer"):
                self._update(self._assets(), target=target)
        self.assertEqual(self.restarted, [])

    def test_arbitrary_version_strings_are_refused(self):
        for target in ("../../etc/passwd", "2.10", "v2.10.0", "2.10.0; rm -rf"):
            with self.assertRaises(main.CliError):
                self._update(self._assets(), target=target)

    def test_script_must_declare_the_target_version_and_compile(self):
        lying = self._assets(script_body=b'VERSION = "9.9.9"\n')
        with self.assertRaisesRegex(main.CliError, "does not declare"):
            self._update(lying)
        broken = self._assets(
            script_body=b'VERSION = "2.10.0"\ndef broken(:\n'
        )
        main._UPDATE_LOCK = threading.Lock()
        with self.assertRaisesRegex(main.CliError, "does not compile"):
            self._update(broken)
        with open(self.script) as handle:
            self.assertIn('VERSION = "2.9.0"', handle.read())

    def test_web_bundle_path_traversal_is_refused(self):
        assets = self._assets(
            web_files={"index.html": b"new", "../evil.txt": b"evil"}
        )
        with self.assertRaisesRegex(main.CliError, "unsafe path"):
            self._update(assets)
        self.assertFalse(os.path.exists(os.path.join(self._tmp, "evil.txt")))
        with open(os.path.join(self.web, "index.html")) as handle:
            self.assertEqual(handle.read(), "old web")


    def test_version_with_trailing_newline_is_refused(self):
        with self.assertRaises(main.CliError):
            self._update(self._assets(), target="2.10.0\n")

    def test_duplicate_checksum_line_is_refused(self):
        assets = self._assets()
        assets["SHA256SUMS.txt"] += assets["SHA256SUMS.txt"].splitlines(True)[0]
        with self.assertRaisesRegex(main.CliError, "duplicate checksum"):
            self._update(assets)
        self.assertEqual(self.restarted, [])

    def test_recent_pending_marker_refuses_second_update(self):
        marker = {
            "started_at": datetime.now(timezone.utc).isoformat(),
        }
        with open(self.script + ".update.json", "w") as handle:
            json.dump(marker, handle)
        with self.assertRaisesRegex(main.CliError, "still being confirmed"):
            self._update(self._assets())
        self.assertEqual(self.restarted, [])

    def test_stale_pending_marker_does_not_block_forever(self):
        marker = {
            "started_at": (
                datetime.now(timezone.utc) - timedelta(hours=1)
            ).isoformat(),
        }
        with open(self.script + ".update.json", "w") as handle:
            json.dump(marker, handle)
        result = self._update(self._assets())
        self.assertEqual(result["to"], "2.10.0")

    def test_flock_held_elsewhere_refuses_and_is_never_stolen_by_age(self):
        # Another process mid-update holds the flock: 409, however old
        # the lock file looks. There is no mtime stealing window.
        held = main._acquire_update_file_lock(self.script)
        try:
            old = time.time() - 3600
            os.utime(self.script + ".update.lock", (old, old))
            with self.assertRaisesRegex(main.CliError, "already in progress"):
                self._update(self._assets())
            self.assertEqual(self.restarted, [])
        finally:
            main._release_update_file_lock(held)
        # Released (or owner died): the leftover lock file blocks nobody,
        # and it is not unlinked — unlinking a flock file would let a
        # third process lock a fresh inode instead.
        main._UPDATE_LOCK = threading.Lock()
        result = self._update(self._assets())
        self.assertEqual(result["to"], "2.10.0")
        self.assertTrue(os.path.exists(self.script + ".update.lock"))

    def test_successful_update_holds_flock_until_the_reexec(self):
        self._update(self._assets())
        # Still held after perform returns: only the re-exec (O_CLOEXEC
        # closing the fd) or an explicit release drops it, so nothing
        # can sneak an update into the gap before the exec.
        with self.assertRaisesRegex(main.CliError, "already in progress"):
            main._acquire_update_file_lock(self.script)
        if main.fcntl is not None:
            import fcntl

            fd = main._HELD_UPDATE_FILE_LOCK[1]
            self.assertTrue(fcntl.fcntl(fd, fcntl.F_GETFD) & fcntl.FD_CLOEXEC)
        main._release_held_update_lock()
        lock = main._acquire_update_file_lock(self.script)
        main._release_update_file_lock(lock)

    @unittest.skipIf(main.fcntl is None, "flock needs fcntl")
    def test_flock_refuses_across_processes_and_dies_with_the_owner(self):
        holder = subprocess.Popen(
            [sys.executable, "-c",
             "import fcntl, sys, time;"
             "fd = open(sys.argv[1], 'w');"
             "fcntl.flock(fd, fcntl.LOCK_EX);"
             "print('locked', flush=True);"
             "time.sleep(30)",
             self.script + ".update.lock"],
            stdout=subprocess.PIPE, text=True,
        )
        try:
            self.assertEqual(holder.stdout.readline().strip(), "locked")
            with self.assertRaisesRegex(main.CliError, "already in progress"):
                self._update(self._assets())
        finally:
            holder.kill()
            holder.wait()
            holder.stdout.close()
        # Owner died: kernel dropped the flock, no stale-lock reclaim
        # or mtime wait needed.
        main._UPDATE_LOCK = threading.Lock()
        self.assertEqual(self._update(self._assets())["to"], "2.10.0")

    def test_old_backups_are_cleaned_keeping_the_newest(self):
        with open(self.script + ".bak-2.8.0", "w") as handle:
            handle.write("ancient")
        os.makedirs(self.web + ".bak-2.8.0")
        self._update(self._assets())
        self.assertFalse(os.path.exists(self.script + ".bak-2.8.0"))
        self.assertFalse(os.path.exists(self.web + ".bak-2.8.0"))
        self.assertTrue(os.path.exists(self.script + ".bak-2.9.0"))
        self.assertTrue(os.path.isdir(self.web + ".bak-2.9.0"))

    def test_staging_symlink_is_a_clean_error(self):
        staging = self.web + ".new-2.10.0"
        os.symlink(self._tmp, staging)
        with self.assertRaisesRegex(main.CliError, "not a directory"):
            self._update(self._assets())
        self.assertTrue(os.path.islink(staging))
        with open(os.path.join(self.web, "index.html")) as handle:
            self.assertEqual(handle.read(), "old web")

    def test_backup_symlink_is_refused_not_written_through(self):
        target = os.path.join(self._tmp, "victim.txt")
        with open(target, "w") as handle:
            handle.write("victim")
        os.symlink(target, self.script + ".bak-2.9.0")
        with self.assertRaisesRegex(main.CliError, "symlink"):
            self._update(self._assets())
        with open(target) as handle:
            self.assertEqual(handle.read(), "victim")

    def test_web_bundle_member_cap(self):
        files = {"index.html": b"new"}
        files.update({f"f{i}.txt": b"x" for i in range(5)})
        with patch.object(main, "_MAX_WEB_MEMBERS", 3):
            with self.assertRaisesRegex(main.CliError, "too many files"):
                self._update(self._assets(web_files=files))

    def test_redirect_handler_validates_every_hop(self):
        handler = main._UpdateRedirectHandler()
        request = urllib.request.Request(
            "https://github.com/elias001011/sepia-reader/releases/"
            "download/v2.10.0/sepia-2.10.0-server.py"
        )
        for bad in (
            "http://github.com/x",
            "https://evil.example/x",
            "https://github.com.evil.example/x",
        ):
            with self.assertRaises(main.CliError):
                handler.redirect_request(request, None, 302, "Found", {}, bad)
        ok = handler.redirect_request(
            request, None, 302, "Found", {},
            "https://release-assets.githubusercontent.com/x?sig=1",
        )
        self.assertIsNotNone(ok)

    def test_download_has_a_total_deadline(self):
        class SlowResponse:
            def geturl(self):
                return "https://github.com/x"

            def read(self, _size):
                return b"x" * 1024

            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

        clock = iter([0, 0, 100, 200])
        with self.assertRaisesRegex(main.CliError, "too long"):
            main._fetch_bytes(
                "https://github.com/x",
                10 * 1024 * 1024,
                deadline=50,
                opener=lambda request, timeout: SlowResponse(),
                now=lambda: next(clock, 999),
            )

    def test_watchdog_never_kills_an_unconfirmed_pid(self):
        # A live process that is not the Sépia server: PID reuse must
        # not get it killed during rollback.
        sleeper = subprocess.Popen(
            [sys.executable, "-c", "import time; time.sleep(30)"]
        )
        try:
            with open(self.script + ".bak-2.9.0", "w") as handle:
                handle.write('VERSION = "2.9.0"\n')
            marker = self._marker(
                pid=sleeper.pid, pid_start_time=1, web_dir=None,
                web_backup=None,
            )
            kills = []
            spawned = []
            clock = iter([0, 0, 100, 100, 100])
            outcome = main.run_update_watchdog(
                marker,
                timeout=10,
                poll=0,
                # Dead until the watchdog spawns the old version, then
                # it answers as such (the post-spawn probe).
                fetch_health=lambda port, host=None: (
                    {"ok": True, "version": "2.9.0"} if spawned else None
                ),
                kill=lambda pid, sig: kills.append((pid, sig)),
                spawn_server=spawned.append,
                find_listener=lambda port: ([], False),
                sleep=lambda _: None,
                now=lambda: next(clock, 100),
            )
            self.assertEqual(outcome, "rolled-back")
            self.assertEqual(kills, [])
            self.assertIsNone(sleeper.poll())
        finally:
            sleeper.kill()
            sleeper.wait()

    def test_watchdog_rejects_marker_pointing_elsewhere(self):
        marker = self._marker(backup=os.path.join(self._tmp, "elsewhere.py"))
        spawned = []
        outcome = main.run_update_watchdog(
            marker,
            timeout=1,
            poll=0,
            fetch_health=lambda port, host=None: None,
            spawn_server=spawned.append,
            sleep=lambda _: None,
        )
        self.assertEqual(outcome, "invalid-marker")
        self.assertEqual(spawned, [])

    def test_headless_server_updates_without_web(self):
        shutil.rmtree(self.web)
        result = self._update(self._assets())
        self.assertFalse(result["web_updated"])
        with open(self.script) as handle:
            self.assertIn('VERSION = "2.10.0"', handle.read())

    def _marker(self, **overrides):
        marker = {
            "format": 1,
            "from": "2.9.0",
            "to": "2.10.0",
            "pid": 999999,
            "port": 8888,
            "script": self.script,
            "backup": self.script + ".bak-2.9.0",
            "web_dir": self.web,
            "web_backup": self.web + ".bak-2.9.0",
            "argv": [],
            "cwd": self._tmp,
            "host": "127.0.0.1",
            "started_at": datetime.now(timezone.utc).isoformat(),
        }
        marker.update(overrides)
        path = self.script + ".update.json"
        with open(path, "w") as handle:
            json.dump(marker, handle)
        return path

    def test_watchdog_confirms_a_healthy_new_version(self):
        marker = self._marker()
        outcome = main.run_update_watchdog(
            marker,
            timeout=5,
            poll=0,
            fetch_health=lambda port, host=None: {"ok": True, "version": "2.10.0"},
            sleep=lambda _: None,
        )
        self.assertEqual(outcome, "confirmed")
        self.assertFalse(os.path.exists(marker))

    def test_watchdog_needs_consecutive_healthy_answers(self):
        # One healthy healthz from a build that then dies must not
        # confirm the update and drop the rollback marker.
        marker = self._marker()
        answers = iter([
            {"ok": True, "version": "2.10.0"},
            None,
            {"ok": True, "version": "2.10.0"},
            {"ok": True, "version": "2.10.0"},
            {"ok": True, "version": "2.10.0"},
        ])
        outcome = main.run_update_watchdog(
            marker, timeout=5, poll=0,
            fetch_health=lambda port, host=None: next(answers),
            sleep=lambda _: None,
        )
        self.assertEqual(outcome, "confirmed")
        # The flap reset the count: all five answers were consumed.
        with self.assertRaises(StopIteration):
            next(answers)

    def test_auxiliary_manifest_gates_incompatible_bundles(self):
        import types
        legacy = types.SimpleNamespace()  # No API_VERSION marker.
        current = types.SimpleNamespace(API_VERSION=1)
        future = types.SimpleNamespace(API_VERSION=99)
        self.assertTrue(main._auxiliary_compatible("server_tts", legacy))
        self.assertTrue(main._auxiliary_compatible("server_tts", current))
        self.assertFalse(main._auxiliary_compatible("server_tts", future))
        # The real bundle next to main.py declares a compatible API
        # and /healthz reports it.
        status = main._auxiliary_status()
        self.assertEqual(status["server_tts"],
                         {"present": True, "api": 1, "compatible": True})
        self.assertEqual(status["tts_manager"],
                         {"present": True, "api": 1, "compatible": True})
        self.assertEqual(health_payload()["auxiliaries"], status)

    def test_auxiliary_status_never_imports_the_bundle(self):
        # /healthz is the update watchdog's probe: a bundle whose
        # import hangs or explodes must not take health down, and a
        # present-but-broken bundle must read as present/incompatible
        # (so the update warning fires), not as absent.
        with tempfile.TemporaryDirectory() as directory:
            with open(os.path.join(directory, "server_tts.py"), "w") as handle:
                handle.write("API_VERSION = 1\nraise SystemExit('boom')\n")
            with open(os.path.join(directory, "tts_manager.py"), "w") as handle:
                handle.write("def broken(:\n")
            saved = {name: sys.modules.pop(name, None)
                     for name in ("server_tts", "tts_manager")}
            try:
                with patch.object(main, "BASE_DIR", directory):
                    status = main._auxiliary_status()
                self.assertNotIn("server_tts", sys.modules)
                self.assertNotIn("tts_manager", sys.modules)
            finally:
                for name, module in saved.items():
                    if module is not None:
                        sys.modules[name] = module
            self.assertEqual(status["server_tts"],
                             {"present": True, "api": 1, "compatible": True})
            self.assertEqual(status["tts_manager"],
                             {"present": True, "api": None,
                              "compatible": False})

    def test_auxiliary_api_reads_the_last_assignment(self):
        # Python keeps the last top-level assignment; the healthz
        # source read must report the value the module would carry,
        # not the first marker it sees.
        cases = [
            ("API_VERSION = 99\nAPI_VERSION = 1\n", (1, True)),
            ("API_VERSION = 1\nAPI_VERSION = 99\n", (99, True)),
            ("API_VERSION = 1\nAPI_VERSION: int = 2\n", (2, True)),
            ("API_VERSION = 1\nAPI_VERSION: int\n", (1, True)),
            ("API_VERSION = 1\nAPI_VERSION = 'dois'\n", (None, False)),
            ("API_VERSION = 'dois'\nAPI_VERSION = 1\n", (1, True)),
            ("X = 1\n", (None, True)),
        ]
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, "bundle.py")
            for source, expected in cases:
                with open(path, "w") as handle:
                    handle.write(source)
                self.assertEqual(
                    main._auxiliary_api_from_source(path), expected, source)

    def test_incompatible_tts_bundle_degrades_to_unavailable(self):
        import types
        fake = types.SimpleNamespace(API_VERSION=99)
        with patch.dict(sys.modules, {"server_tts": fake}):
            self.assertIsNone(main.tts_backend())
            caps = main.tts_capabilities()
        self.assertFalse(caps["available"])
        self.assertEqual(caps["reason"], "incompatible-runtime")

    def test_download_hashes_incrementally(self):
        class Response:
            def geturl(self):
                return "https://github.com/x"
            def __init__(self):
                self.chunks = iter([b"abc", b"def", b""])
            def read(self, _size):
                return next(self.chunks)
            def __enter__(self):
                return self
            def __exit__(self, *args):
                return False
        hasher = hashlib.sha256()
        data = main._fetch_bytes(
            "https://github.com/x", 1024,
            opener=lambda request, timeout: Response(), digest=hasher,
        )
        self.assertEqual(data, b"abcdef")
        self.assertEqual(hasher.hexdigest(),
                         hashlib.sha256(b"abcdef").hexdigest())

    def test_watchdog_rolls_back_an_unhealthy_update(self):
        # Simulate the swapped-in broken version plus its backups.
        with open(self.script, "w") as handle:
            handle.write('VERSION = "2.10.0"\n# broken\n')
        with open(self.script + ".bak-2.9.0", "w") as handle:
            handle.write('VERSION = "2.9.0"\n# old server\n')
        with open(os.path.join(self.web, "index.html"), "w") as handle:
            handle.write("new web")
        os.makedirs(self.web + ".bak-2.9.0")
        with open(os.path.join(self.web + ".bak-2.9.0", "index.html"), "w") as handle:
            handle.write("old web")
        marker = self._marker()
        spawned = []
        clock = iter([0, 0, 100, 100, 100, 100, 100])
        outcome = main.run_update_watchdog(
            marker,
            timeout=10,
            poll=0,
            fetch_health=lambda port, host=None: (
                {"ok": True, "version": "2.9.0"} if spawned else None
            ),
            spawn_server=spawned.append,
            find_listener=lambda port: ([], False),
            sleep=lambda _: None,
            now=lambda: next(clock, 100),
        )
        self.assertEqual(outcome, "rolled-back")
        with open(self.script) as handle:
            self.assertIn('VERSION = "2.9.0"', handle.read())
        with open(os.path.join(self.web, "index.html")) as handle:
            self.assertEqual(handle.read(), "old web")
        self.assertEqual(len(spawned), 1)
        self.assertFalse(os.path.exists(marker))
        # Double rename left no aside copy behind.
        self.assertEqual(
            [e for e in os.listdir(self._tmp) if ".rollback-" in e], []
        )


    def test_relative_web_dir_cleanup_keeps_the_fresh_backup(self):
        # SEPIA_WEB_DIR=web (relative): listing "." yields
        # "./web.bak-2.9.0" while the fresh backup is "web.bak-2.9.0";
        # a string comparison deleted the backup just created.
        os.makedirs(os.path.join(self._tmp, "web.bak-2.8.0"))
        cwd = os.getcwd()
        os.chdir(self._tmp)
        try:
            result = main.perform_server_update(
                "2.10.0",
                fetch=self._fetch(self._assets()),
                restart=self.restarted.append,
                spawn_watchdog=lambda backup, marker: self.watchdogs.append(
                    (backup, marker)
                ),
                script_path=self.script,
                web_dir="web",
                current_version="2.9.0",
            )
        finally:
            os.chdir(cwd)
        self.assertTrue(result["web_updated"])
        self.assertTrue(os.path.isdir(self.web + ".bak-2.9.0"))
        with open(os.path.join(self.web + ".bak-2.9.0", "index.html")) as handle:
            self.assertEqual(handle.read(), "old web")
        self.assertFalse(os.path.exists(os.path.join(self._tmp, "web.bak-2.8.0")))

    def test_marker_records_the_effective_host_for_the_watchdog(self):
        with patch.object(main, "HOST", "::1"):
            self._update(self._assets())
        with open(self.watchdogs[0][1]) as handle:
            marker = json.load(handle)
        self.assertEqual(marker["host"], "::1")

    def test_watchdog_probes_the_marker_host_with_wildcard_fallback(self):
        probed = []

        def fetch_health(port, host=None):
            probed.append((port, host))
            return {"ok": True, "version": "2.10.0"}

        marker = self._marker(host="192.0.2.10")
        outcome = main.run_update_watchdog(
            marker, timeout=5, poll=0, fetch_health=fetch_health,
            sleep=lambda _: None,
        )
        self.assertEqual(outcome, "confirmed")
        # Three consecutive confirmations, all on the marker host.
        self.assertEqual(probed, [(8888, "192.0.2.10")] * 3)
        # Wildcards dial their loopback; a specific host dials itself,
        # IPv6 bracketed.
        urls = []

        class Response:
            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

            def read(self, size):
                return b'{"ok": true, "version": "2.10.0"}'

        def fake_urlopen(url, timeout):
            urls.append(url)
            return Response()

        with patch.object(main.urllib.request, "urlopen", fake_urlopen):
            for host in ("0.0.0.0", "::", "::1", "192.0.2.10", None,
                         "fe80::1%eth0"):
                self.assertTrue(main._watchdog_health(8888, host)["ok"])
        self.assertEqual(urls, [
            "http://127.0.0.1:8888/healthz",
            "http://[::1]:8888/healthz",
            "http://[::1]:8888/healthz",
            "http://192.0.2.10:8888/healthz",
            "http://127.0.0.1:8888/healthz",
            # Zone id percent-encoded, or urlopen rejects the URL.
            "http://[fe80::1%25eth0]:8888/healthz",
        ])

    def test_watchdog_health_read_is_capped(self):
        reads = []

        class Flood:
            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

            def read(self, size):
                reads.append(size)
                return b"x" * size

        with patch.object(
            main.urllib.request, "urlopen", lambda url, timeout: Flood()
        ):
            self.assertIsNone(main._watchdog_health(8888, "127.0.0.1"))
        self.assertEqual(reads, [main._MAX_HEALTH_BYTES + 1])

    def test_watchdog_superseded_marker_is_never_confirmed_or_removed(self):
        # The watchdog outlived its window; a newer update replaced the
        # marker. Confirming must not delete the new update's marker.
        marker = self._marker()

        def fetch_health(port, host=None):
            with open(marker, "w") as handle:
                json.dump({"to": "2.11.0", "newer": True}, handle)
            return {"ok": True, "version": "2.10.0"}

        outcome = main.run_update_watchdog(
            marker, timeout=5, poll=0, fetch_health=fetch_health,
            sleep=lambda _: None,
        )
        self.assertEqual(outcome, "superseded")
        with open(marker) as handle:
            self.assertEqual(json.load(handle)["to"], "2.11.0")

    def test_watchdog_superseded_marker_is_never_rolled_back(self):
        with open(self.script, "w") as handle:
            handle.write('VERSION = "2.10.0"\n# newer update\n')
        with open(self.script + ".bak-2.9.0", "w") as handle:
            handle.write('VERSION = "2.9.0"\n')
        marker = self._marker()
        spawned = []

        def fetch_health(port, host=None):
            with open(marker, "w") as handle:
                json.dump({"to": "2.11.0", "newer": True}, handle)
            return None

        clock = iter([0, 0, 100, 100])
        outcome = main.run_update_watchdog(
            marker, timeout=10, poll=0, fetch_health=fetch_health,
            spawn_server=spawned.append,
            find_listener=lambda port: ([], False),
            sleep=lambda _: None,
            now=lambda: next(clock, 100),
        )
        self.assertEqual(outcome, "superseded")
        self.assertEqual(spawned, [])
        with open(self.script) as handle:
            self.assertIn("newer update", handle.read())
        with open(marker) as handle:
            self.assertEqual(json.load(handle)["to"], "2.11.0")

    def _broken_with_backups(self):
        with open(self.script, "w") as handle:
            handle.write('VERSION = "2.10.0"\n# broken\n')
        with open(self.script + ".bak-2.9.0", "w") as handle:
            handle.write('VERSION = "2.9.0"\n# old server\n')

    def test_watchdog_stops_supervisor_restarted_broken_process(self):
        # Supervisor restarted the broken build under a new PID: it is
        # the listener, its cmdline names the script and it started
        # after the update began, so identity is confirmed and it is
        # stopped; then the old version is spawned.
        self._broken_with_backups()
        sleeper = subprocess.Popen(
            [sys.executable, "-c", "import time; time.sleep(30)", self.script]
        )
        try:
            marker = self._marker(
                web_dir=None, web_backup=None,
                started_at=(
                    datetime.now(timezone.utc) - timedelta(minutes=5)
                ).isoformat(),
            )
            spawned = []

            def kill_and_reap(pid, sig):
                os.kill(pid, sig)
                sleeper.wait(timeout=5)

            clock = iter([0, 0, 100, 100])
            outcome = main.run_update_watchdog(
                marker, timeout=10, poll=0,
                fetch_health=lambda port, host=None: (
                    {"ok": True, "version": "2.9.0"} if spawned else None
                ),
                kill=kill_and_reap,
                spawn_server=spawned.append,
                find_listener=lambda port: (
                    ([sleeper.pid], True)
                    if sleeper.poll() is None else ([], False)
                ),
                sleep=lambda _: None,
                now=lambda: next(clock, 100),
            )
            self.assertEqual(outcome, "rolled-back")
            self.assertIsNotNone(sleeper.poll())
            self.assertEqual(len(spawned), 1)
            self.assertFalse(os.path.exists(marker))
            with open(self.script) as handle:
                self.assertIn('VERSION = "2.9.0"', handle.read())
        finally:
            if sleeper.poll() is None:
                sleeper.kill()
                sleeper.wait()

    def test_watchdog_leaves_marker_when_listener_identity_unconfirmed(self):
        # Same listener shape, but it started before this update (or
        # cannot be proven ours): never kill it, never spawn into its
        # port, never delete the marker and give up.
        self._broken_with_backups()
        sleeper = subprocess.Popen(
            [sys.executable, "-c", "import time; time.sleep(30)", self.script]
        )
        try:
            marker = self._marker(
                web_dir=None, web_backup=None,
                started_at=(
                    datetime.now(timezone.utc) + timedelta(hours=1)
                ).isoformat(),
            )
            spawned, kills = [], []
            clock = iter([0, 0, 100, 100])
            outcome = main.run_update_watchdog(
                marker, timeout=10, poll=0,
                fetch_health=lambda port, host=None: None,
                kill=lambda pid, sig: kills.append((pid, sig)),
                spawn_server=spawned.append,
                find_listener=lambda port: ([sleeper.pid], True),
                sleep=lambda _: None,
                now=lambda: next(clock, 100),
            )
            self.assertEqual(outcome, "rollback-incomplete")
            self.assertEqual(kills, [])
            self.assertEqual(spawned, [])
            self.assertIsNone(sleeper.poll())
            # Marker left in place: update_pending stays visible and
            # the restored files load on its next restart.
            self.assertTrue(os.path.exists(marker))
            with open(self.script) as handle:
                self.assertIn('VERSION = "2.9.0"', handle.read())
        finally:
            sleeper.kill()
            sleeper.wait()

    def test_deferred_restart_is_left_to_the_caller(self):
        # The HTTP handler writes the 202 before scheduling the
        # restart; perform itself must not schedule it in that mode.
        result = self._update(self._assets(), defer_restart=True)
        self.assertEqual(result["to"], "2.10.0")
        self.assertEqual(self.restarted, [])
        self.assertEqual(len(self.watchdogs), 1)

    def test_manual_backups_survive_cleanup(self):
        # web.bak-antes-do-tema is the operator's own copy, not
        # updater state: only .bak-<x.y.z> is swept.
        manual_web = self.web + ".bak-antes-do-tema"
        os.makedirs(manual_web)
        with open(os.path.join(manual_web, "index.html"), "w") as handle:
            handle.write("manual")
        with open(self.script + ".bak-manual", "w") as handle:
            handle.write("manual")
        os.makedirs(self.web + ".bak-2.8.0")
        self._update(self._assets())
        with open(os.path.join(manual_web, "index.html")) as handle:
            self.assertEqual(handle.read(), "manual")
        self.assertTrue(os.path.exists(self.script + ".bak-manual"))
        self.assertFalse(os.path.exists(self.web + ".bak-2.8.0"))

    def test_recovery_restores_web_lost_between_swap_renames(self):
        # Death after web -> web.bak-<from>, before staging -> web:
        # marker pending, no web/, backup and staging both present.
        os.rename(self.web, self.web + ".bak-2.9.0")
        staging = self.web + ".new-2.10.0"
        os.makedirs(staging)
        with open(os.path.join(staging, "index.html"), "w") as handle:
            handle.write("new web")
        marker = self._marker()
        # The script that died mid-swap was still the old version.
        with patch.object(main, "VERSION", "2.9.0"):
            self.assertTrue(
                main._recover_missing_web(self.script, self.web)
            )
        with open(os.path.join(self.web, "index.html")) as handle:
            # This script is the version the update came from, so the
            # old bundle is the consistent one to restore.
            self.assertEqual(handle.read(), "old web")
        # Marker stays: a watchdog, if any, still owns the decision.
        self.assertTrue(os.path.exists(marker))

    def test_recovery_prefers_staging_when_script_is_the_new_version(self):
        os.rename(self.web, self.web + ".bak-2.9.0")
        staging = self.web + ".new-2.10.0"
        os.makedirs(staging)
        with open(os.path.join(staging, "index.html"), "w") as handle:
            handle.write("new web")
        self._marker()
        with patch.object(main, "VERSION", "2.10.0"):
            self.assertTrue(
                main._recover_missing_web(self.script, self.web)
            )
        with open(os.path.join(self.web, "index.html")) as handle:
            self.assertEqual(handle.read(), "new web")

    def test_recovery_fills_the_empty_dir_a_previous_start_left(self):
        # makedirs(WEB_DIR) on the start after the death created an
        # empty web/; recovery still restores into it.
        os.rename(self.web, self.web + ".bak-2.9.0")
        os.makedirs(self.web)
        self._marker()
        self.assertTrue(main._recover_missing_web(self.script, self.web))
        with open(os.path.join(self.web, "index.html")) as handle:
            self.assertEqual(handle.read(), "old web")

    def test_recovery_never_races_a_live_updater(self):
        # Another process holds the update flock mid-swap: recovery
        # leaves its renames alone. Once it is gone, recovery works.
        os.rename(self.web, self.web + ".bak-2.9.0")
        self._marker()
        held = main._acquire_update_file_lock(self.script)
        try:
            self.assertFalse(
                main._recover_missing_web(self.script, self.web)
            )
            self.assertFalse(os.path.exists(self.web))
        finally:
            main._release_update_file_lock(held)
        self.assertTrue(main._recover_missing_web(self.script, self.web))
        with open(os.path.join(self.web, "index.html")) as handle:
            self.assertEqual(handle.read(), "old web")

    def test_update_recovers_missing_web_instead_of_going_headless(self):
        # No marker (stale one already removed), web/ gone, but an
        # updater backup remains: the update must restore and then
        # update the bundle, not skip it forever.
        os.rename(self.web, self.web + ".bak-2.9.0")
        result = self._update(self._assets())
        self.assertTrue(result["web_updated"])
        with open(os.path.join(self.web, "index.html")) as handle:
            self.assertEqual(handle.read(), "new web")

    def test_update_refuses_when_bundle_leftovers_are_unusable(self):
        shutil.rmtree(self.web)
        os.makedirs(self.web + ".bak-2.8.0")  # no index.html inside
        with self.assertRaisesRegex(main.CliError, "web bundle is missing"):
            self._update(self._assets())
        self.assertEqual(self.restarted, [])
        with open(self.script) as handle:
            self.assertIn('VERSION = "2.9.0"', handle.read())

    def test_manual_backup_alone_does_not_make_it_serve_web(self):
        shutil.rmtree(self.web)
        manual = self.web + ".bak-antes-do-tema"
        os.makedirs(manual)
        with open(os.path.join(manual, "index.html"), "w") as handle:
            handle.write("manual")
        result = self._update(self._assets())
        self.assertFalse(result["web_updated"])
        self.assertTrue(os.path.isdir(manual))

    def test_failed_swap_rolls_back_script_and_web(self):
        # Watchdog spawn fails after both swaps: old script and old
        # web come back (double rename, no aside left), marker gone.
        def boom(backup, marker):
            raise OSError("cannot spawn")

        with self.assertRaises(OSError):
            main.perform_server_update(
                "2.10.0",
                fetch=self._fetch(self._assets()),
                restart=self.restarted.append,
                spawn_watchdog=boom,
                script_path=self.script,
                web_dir=self.web,
                current_version="2.9.0",
            )
        with open(self.script) as handle:
            self.assertIn('VERSION = "2.9.0"', handle.read())
        with open(os.path.join(self.web, "index.html")) as handle:
            self.assertEqual(handle.read(), "old web")
        self.assertFalse(os.path.exists(self.script + ".update.json"))
        self.assertEqual(
            [e for e in os.listdir(self._tmp) if ".rollback-" in e], []
        )

    def test_watchdog_restore_failure_keeps_marker(self):
        # Backup script missing: restore raises, and the watchdog must
        # say rollback-incomplete with the marker kept — not swallow
        # the error and declare rolled-back.
        self._broken_with_backups()
        os.unlink(self.script + ".bak-2.9.0")
        marker = self._marker(web_dir=None, web_backup=None)
        spawned = []
        clock = iter([0, 0, 100, 100])
        outcome = main.run_update_watchdog(
            marker, timeout=10, poll=0,
            fetch_health=lambda port, host=None: None,
            spawn_server=spawned.append,
            find_listener=lambda port: ([], False),
            sleep=lambda _: None,
            now=lambda: next(clock, 100),
        )
        self.assertEqual(outcome, "rollback-incomplete")
        self.assertEqual(spawned, [])
        self.assertTrue(os.path.exists(marker))

    def test_watchdog_web_restore_failure_keeps_marker(self):
        self._broken_with_backups()
        # web_backup is a file and web/ has no bundle: nothing usable
        # to rename into place.
        with open(self.web + ".bak-2.9.0", "w") as handle:
            handle.write("not a bundle")
        os.unlink(os.path.join(self.web, "index.html"))
        marker = self._marker()
        spawned = []
        clock = iter([0, 0, 100, 100])
        outcome = main.run_update_watchdog(
            marker, timeout=10, poll=0,
            fetch_health=lambda port, host=None: None,
            spawn_server=spawned.append,
            find_listener=lambda port: ([], False),
            sleep=lambda _: None,
            now=lambda: next(clock, 100),
        )
        self.assertEqual(outcome, "rollback-incomplete")
        self.assertEqual(spawned, [])
        self.assertTrue(os.path.exists(marker))

    def test_watchdog_spawn_failure_and_unanswered_spawn_keep_marker(self):
        for spawn in (
            lambda marker: (_ for _ in ()).throw(OSError("no exec")),
            lambda marker: None,  # spawns, but never answers
        ):
            self._broken_with_backups()
            marker = self._marker(web_dir=None, web_backup=None)
            clock = iter([0, 0, 100, 100])
            outcome = main.run_update_watchdog(
                marker, timeout=10, poll=0,
                fetch_health=lambda port, host=None: None,
                spawn_server=spawn,
                find_listener=lambda port: ([], False),
                sleep=lambda _: None,
                now=lambda: next(clock, 100),
            )
            self.assertEqual(outcome, "rollback-incomplete")
            self.assertTrue(os.path.exists(marker))
            os.unlink(marker)

    def test_watchdog_listener_lookup_failure_keeps_marker(self):
        self._broken_with_backups()
        marker = self._marker(web_dir=None, web_backup=None)
        spawned = []

        def broken_lookup(port):
            raise OSError("no /proc")

        clock = iter([0, 0, 100, 100])
        outcome = main.run_update_watchdog(
            marker, timeout=10, poll=0,
            fetch_health=lambda port, host=None: None,
            spawn_server=spawned.append,
            find_listener=broken_lookup,
            sleep=lambda _: None,
            now=lambda: next(clock, 100),
        )
        self.assertEqual(outcome, "rollback-incomplete")
        self.assertEqual(spawned, [])
        self.assertTrue(os.path.exists(marker))

    def test_watchdog_under_systemd_never_spawns_a_duplicate(self):
        # INVOCATION_ID: systemd owns the restart (RestartSec may be
        # longer than the probe window). Files are restored, the
        # marker stays, and no second server is spawned.
        self._broken_with_backups()
        marker = self._marker(web_dir=None, web_backup=None)
        spawned = []
        clock = iter([0, 0, 100, 100])
        with patch.dict(os.environ, {"INVOCATION_ID": "abc123"}):
            outcome = main.run_update_watchdog(
                marker, timeout=10, poll=0,
                fetch_health=lambda port, host=None: None,
                spawn_server=spawned.append,
                find_listener=lambda port: ([], False),
                sleep=lambda _: None,
                now=lambda: next(clock, 100),
            )
        self.assertEqual(outcome, "rollback-incomplete")
        self.assertEqual(spawned, [])
        self.assertTrue(os.path.exists(marker))
        with open(self.script) as handle:
            self.assertIn('VERSION = "2.9.0"', handle.read())

    def test_unbuffered_flag_survives_watchdog_exec_and_spawn(self):
        with patch.object(main.subprocess, "Popen") as popen:
            main._spawn_update_watchdog("/tmp/backup.py", "/tmp/marker.json")
        args = popen.call_args[0][0]
        self.assertEqual(args[1], "-u")

        execs = []
        with patch.object(main.os, "execv",
                          side_effect=lambda exe, argv: execs.append(argv)), \
                patch.object(main.time, "sleep", lambda _: None):
            thread = main._schedule_restart("/tmp/main.py")
            thread.join(timeout=5)
        self.assertEqual(execs[0][1], "-u")
        self.assertEqual(execs[0][2], "/tmp/main.py")

        # The watchdog's own spawn of the restored server too.
        self._broken_with_backups()
        marker = self._marker(web_dir=None, web_backup=None)
        clock = iter([0, 0, 100, 100])
        with patch.object(main.subprocess, "Popen") as popen:
            outcome = main.run_update_watchdog(
                marker, timeout=10, poll=0,
                fetch_health=lambda port, host=None: (
                    {"ok": True, "version": "2.9.0"}
                    if popen.called else None
                ),
                find_listener=lambda port: ([], False),
                sleep=lambda _: None,
                now=lambda: next(clock, 100),
            )
        self.assertEqual(outcome, "rolled-back")
        self.assertEqual(popen.call_args[0][0][1], "-u")

    def test_web_bundle_modes_come_from_the_tar_masked(self):
        buffer = io.BytesIO()
        with tarfile.open(fileobj=buffer, mode="w:gz") as bundle:
            for name, content, mode in (
                ("index.html", b"new", 0o4755),  # setuid must be masked
                ("assets/", b"", 0o751),
                ("assets/app.js", b"js", 0o640),
            ):
                info = tarfile.TarInfo(name)
                info.size = len(content)
                info.mode = mode
                if name.endswith("/"):
                    info.type = tarfile.DIRTYPE
                bundle.addfile(info, io.BytesIO(content))
        staging = os.path.join(self._tmp, "staging")
        old_umask = os.umask(0o077)
        try:
            main._extract_web_bundle(buffer.getvalue(), staging)
        finally:
            os.umask(old_umask)
        mode = lambda path: os.stat(path).st_mode & 0o7777
        self.assertEqual(mode(os.path.join(staging, "index.html")), 0o755)
        self.assertEqual(mode(os.path.join(staging, "assets")), 0o751)
        self.assertEqual(
            mode(os.path.join(staging, "assets", "app.js")), 0o640
        )

    def test_web_root_mode_and_symlink_survive_the_update(self):
        # web/ is a symlink to the real bundle elsewhere, with a mode
        # the operator chose for their proxy. The swap must happen at
        # the target, keeping both.
        real_web = os.path.join(self._tmp, "real-web")
        os.rename(self.web, real_web)
        os.symlink(real_web, self.web)
        os.chmod(real_web, 0o751)
        result = self._update(self._assets())
        self.assertTrue(result["web_updated"])
        self.assertTrue(os.path.islink(self.web))
        self.assertEqual(os.path.realpath(self.web), real_web)
        with open(os.path.join(real_web, "index.html")) as handle:
            self.assertEqual(handle.read(), "new web")
        self.assertEqual(os.stat(real_web).st_mode & 0o777, 0o751)
        with open(
            os.path.join(real_web + ".bak-2.9.0", "index.html")
        ) as handle:
            self.assertEqual(handle.read(), "old web")


class ServerUpdateEndpointTest(unittest.TestCase):
    """The endpoint itself: admin auth or nothing."""

    def setUp(self):
        self._tmp = tempfile.mkdtemp()
        self._web, self._data, self._token = main.WEB_DIR, main.DATA_DIR, main.TOKEN
        main.WEB_DIR = os.path.join(self._tmp, "web")
        main.DATA_DIR = os.path.join(self._tmp, "data")
        os.makedirs(main.WEB_DIR, exist_ok=True)
        self._server = Server(("127.0.0.1", 0), main.Handler)
        self._port = self._server.server_address[1]
        self._thread = threading.Thread(
            target=self._server.serve_forever, daemon=True
        )
        self._thread.start()

    def tearDown(self):
        self._server.shutdown()
        self._server.server_close()
        self._thread.join(timeout=5)
        main.WEB_DIR, main.DATA_DIR, main.TOKEN = self._web, self._data, self._token
        shutil.rmtree(self._tmp, ignore_errors=True)

    def _post(self, body, headers=None):
        request = urllib.request.Request(
            f"http://127.0.0.1:{self._port}/api/server-update",
            data=json.dumps(body).encode(),
            headers={"Content-Type": "application/json", **(headers or {})},
            method="POST",
        )
        try:
            with urllib.request.urlopen(request, timeout=5) as response:
                return response.status, json.loads(response.read())
        except urllib.error.HTTPError as error:
            return error.code, json.loads(error.read())

    def test_healthz_advertises_self_update(self):
        with urllib.request.urlopen(
            f"http://127.0.0.1:{self._port}/healthz", timeout=5
        ) as response:
            payload = json.loads(response.read())
        self.assertTrue(payload["self_update"])
        self.assertEqual(payload["version"], main.VERSION)


    def test_update_without_configured_token_is_refused_even_on_loopback(self):
        # Behind a local reverse proxy every remote caller is loopback;
        # loopback alone must never authorize replacing code.
        main.TOKEN = ""
        with patch.object(main, "perform_server_update") as perform:
            status, payload = self._post({"version": "2.10.0"})
            self.assertEqual(status, 403)
            self.assertIn("SEPIA_TOKEN", payload["error"])
            perform.assert_not_called()

    def test_healthz_reports_whether_remote_update_is_enabled(self):
        main.TOKEN = ""
        with urllib.request.urlopen(
            f"http://127.0.0.1:{self._port}/healthz", timeout=5
        ) as response:
            payload = json.loads(response.read())
        self.assertTrue(payload["self_update"])
        self.assertFalse(payload["self_update_enabled"])
        main.TOKEN = "secret-token"
        with urllib.request.urlopen(
            f"http://127.0.0.1:{self._port}/healthz", timeout=5
        ) as response:
            payload = json.loads(response.read())
        self.assertTrue(payload["self_update_enabled"])

    def test_update_without_valid_token_is_refused(self):
        main.TOKEN = "secret-token"
        with patch.object(main, "perform_server_update") as perform:
            status, _ = self._post({"version": "2.10.0"})
            self.assertEqual(status, 401)
            status, _ = self._post(
                {"version": "2.10.0"}, {"Authorization": "Bearer wrong"}
            )
            self.assertEqual(status, 401)
            perform.assert_not_called()

    def test_update_with_token_reaches_the_updater(self):
        main.TOKEN = "secret-token"
        events = []
        original_send = main.Handler._send_json

        def recording_send(handler, status, payload):
            events.append(("send", status))
            return original_send(handler, status, payload)

        with patch.object(
            main,
            "perform_server_update",
            return_value={"ok": True, "from": "2.9.0", "to": "2.10.0"},
        ) as perform, patch.object(
            main, "_schedule_restart",
            side_effect=lambda script: events.append(("restart", script)),
        ) as schedule, patch.object(
            main.Handler, "_send_json", recording_send
        ):
            status, payload = self._post(
                {"version": "2.10.0"},
                {"Authorization": "Bearer secret-token"},
            )
            # The restart is scheduled in the handler thread after the
            # response is written; give it a moment to land.
            for _ in range(100):
                if len(events) == 2:
                    break
                time.sleep(0.05)
        self.assertEqual(status, 202)
        self.assertEqual(payload["to"], "2.10.0")
        perform.assert_called_once_with("2.10.0", defer_restart=True)
        schedule.assert_called_once()
        # 202 first, restart after: exec'ing first could cut the
        # response at a proxy.
        self.assertEqual(
            [event[0] for event in events], ["send", "restart"]
        )

    def test_client_cannot_supply_a_url_or_code(self):
        main.TOKEN = "secret-token"
        with patch.object(main, "perform_server_update") as perform:
            status, _ = self._post(
                {"url": "https://evil.example/x.py"},
                {"Authorization": "Bearer secret-token"},
            )
        self.assertEqual(status, 400)
        perform.assert_not_called()

    def _chunked(self, method, path, body, headers=None):
        import http.client

        connection = http.client.HTTPConnection(
            "127.0.0.1", self._port, timeout=5
        )
        try:
            connection.request(
                method, path, body=iter([body]),
                headers=headers or {}, encode_chunked=True,
            )
            response = connection.getresponse()
            return response.status, response.read()
        finally:
            connection.close()

    def test_chunked_update_request_is_refused_not_read_as_latest(self):
        # A chunked body was read as Content-Length 0 = {} = "update
        # to latest". It must be refused before the updater runs.
        main.TOKEN = "secret-token"
        with patch.object(main, "perform_server_update") as perform:
            status, _ = self._chunked(
                "POST", "/api/server-update",
                b'{"version": "2.10.0"}',
                {"Content-Type": "application/json",
                 "Authorization": "Bearer secret-token"},
            )
        self.assertEqual(status, 411)
        perform.assert_not_called()

    def test_chunked_put_replace_does_not_wipe_the_collection(self):
        main.TOKEN = ""
        os.makedirs(main.DATA_DIR, exist_ok=True)
        documents = [{"id": "a", "updatedAt": "2026-08-27T01:00:00"}]
        with open(os.path.join(main.DATA_DIR, "documents.json"), "w") as fh:
            json.dump(documents, fh)
        status, _ = self._chunked(
            "PUT", "/api/documents", b"[]",
            {"Content-Type": "application/json"},
        )
        self.assertEqual(status, 411)
        with open(os.path.join(main.DATA_DIR, "documents.json")) as fh:
            self.assertEqual(json.load(fh), documents)

    def _raw_http(self, method, path, body=None, headers=None):
        import http.client

        connection = http.client.HTTPConnection(
            "127.0.0.1", self._port, timeout=5
        )
        try:
            connection.request(
                method, path, body=body, headers=headers or {}
            )
            response = connection.getresponse()
            return response.status, response.read()
        finally:
            connection.close()

    def test_corrupt_json_on_disk_returns_500_and_preserves_file(self):
        main.TOKEN = ""
        os.makedirs(main.DATA_DIR, exist_ok=True)
        path = os.path.join(main.DATA_DIR, "documents.json")
        with open(path, "w") as fh:
            fh.write("{not valid json")
        get_status, _ = self._raw_http("GET", "/api/documents")
        self.assertEqual(get_status, 500)
        put_status, _ = self._raw_http(
            "PUT",
            "/api/documents",
            b'[{"id": "new", "updatedAt": "2026-08-27T01:00:00"}]',
            {"Content-Type": "application/json", "X-Sepia-Write-Mode": "merge"},
        )
        self.assertEqual(put_status, 500)
        with open(path) as fh:
            self.assertEqual(fh.read(), "{not valid json")

    def test_empty_put_body_is_rejected_and_preserves_collection(self):
        main.TOKEN = ""
        os.makedirs(main.DATA_DIR, exist_ok=True)
        documents = [{"id": "keep", "updatedAt": "2026-08-27T01:00:00"}]
        path = os.path.join(main.DATA_DIR, "documents.json")
        with open(path, "w") as fh:
            json.dump(documents, fh)
        status, _ = self._raw_http(
            "PUT",
            "/api/documents",
            b"",
            {"Content-Type": "application/json"},
        )
        self.assertEqual(status, 400)
        with open(path) as fh:
            self.assertEqual(json.load(fh), documents)

    def test_merge_records_purges_expired_tombstones(self):
        existing = [
            {
                "id": "expired",
                "updatedAt": "2026-01-01T00:00:00Z",
                "deletedAt": "2026-01-01T00:00:00Z",
            },
            {
                "id": "recent-del",
                "updatedAt": "2026-08-25T00:00:00Z",
                "deletedAt": "2026-08-25T00:00:00Z",
            },
            {
                "id": "live-old",
                "updatedAt": "2025-01-01T00:00:00Z",
            },
        ]
        cutoff = main.datetime(2026, 7, 25, tzinfo=main.timezone.utc)
        merged = main.merge_records(existing, [], purge_before=cutoff)
        ids = {item["id"] for item in merged}
        self.assertEqual(ids, {"recent-del", "live-old"})


if __name__ == "__main__":
    unittest.main()
