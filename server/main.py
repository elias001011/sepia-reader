#!/usr/bin/env python3
"""Sépia Reader: static web build and small, atomic JSON sync API."""

import argparse
import ast
import errno
import hashlib
import hmac
import importlib.util
import io
import ipaddress
import uuid
import gzip
import json
import mimetypes
import os
import posixpath
import re
import shutil
import signal
import socket
import subprocess
import sys
import tarfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone, timedelta
from email.utils import parsedate_to_datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

try:
    import fcntl
except ImportError:  # Windows: the updater lock falls back to O_EXCL.
    fcntl = None


BASE_DIR = os.path.dirname(os.path.abspath(__file__))
WEB_DIR = os.environ.get("SEPIA_WEB_DIR", os.path.join(BASE_DIR, "web"))
DATA_DIR = os.environ.get("SEPIA_DATA_DIR", os.path.join(BASE_DIR, "data"))
PORT = int(os.environ.get("SEPIA_PORT", "8888"))
HOST = os.environ.get("SEPIA_HOST", "0.0.0.0")
TOKEN = os.environ.get("SEPIA_TOKEN", "")
VERSION = "3.0.1"
# Auxiliary bundle interface versions (server_tts.py / tts_manager.py
# declare API_VERSION; the updater swaps only this script + web/, so
# an old bundle can sit next to a new main.py). AUXILIARY_API is the
# newest interface this script knows how to call; the minimum is the
# oldest it still calls compatibly. A bundle with no marker predates
# the manifest and counts as interface 0, which this script still
# speaks — so updating main.py alone never breaks a working TTS
# bundle. When a call signature here changes, raise the minimum:
# unmarked/incompatible bundles then degrade to "TTS unavailable"
# (and show in /healthz) instead of exploding inside a route.
AUXILIARY_API = {"server_tts": 1, "tts_manager": 1}
AUXILIARY_API_MINIMUM = {"server_tts": 0, "tts_manager": 0}
# Old clients omitted the timezone. Operators can explicitly select the
# legacy client timezone; the host's local zone is the compatibility default.
LEGACY_TIMEZONE = os.environ.get("SEPIA_LEGACY_TIMEZONE", "")


def legacy_timezone():
    if not LEGACY_TIMEZONE:
        return datetime.now().astimezone().tzinfo
    offset = re.fullmatch(r"([+-])(\d{2}):(\d{2})", LEGACY_TIMEZONE)
    if offset:
        hours, minutes = int(offset[2]), int(offset[3])
        if hours > 23 or minutes > 59:
            raise ValueError("Invalid legacy timezone offset")
        delta = timedelta(hours=hours, minutes=minutes)
        return timezone(delta if offset[1] == "+" else -delta)
    from zoneinfo import ZoneInfo  # Only explicit IANA zones need Python 3.9+.
    return ZoneInfo(LEGACY_TIMEZONE)


def canonical_record(record):
    result = dict(record)
    for key in ("createdAt", "updatedAt", "deletedAt", "settingsUpdatedAt"):
        value = result.get(key)
        if not isinstance(value, str):
            continue
        try:
            parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
        except ValueError:
            continue
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=legacy_timezone())
        result[key] = parsed.astimezone(timezone.utc).isoformat()
    return result


def canonical_payload(value):
    if isinstance(value, list):
        return [canonical_record(r) if isinstance(r, dict) else r for r in value]
    return canonical_record(value) if isinstance(value, dict) else value


def mutation_time(records):
    """A monotonic stamp that beats every record it is compared against.

    A device with a fast clock can leave ``updatedAt`` (or a tombstone's
    ``deletedAt``) in the future; stamping a new mutation with plain
    wall-clock ``now`` would lose the merge against that record and the
    mutation — e.g. a deletion tombstone — would silently resurrect.
    Callers must pass every collection the stamp has to outrank.
    """
    now = datetime.now(timezone.utc)
    for record in records:
        for key in ("updatedAt", "deletedAt"):
            previous = _record_time(record, key)
            if previous >= now:
                now = previous + timedelta(microseconds=1)
    return now.isoformat()

MAX_BODY_BYTES = 64 * 1024 * 1024
MERGE_HEADER = "X-Sepia-Write-Mode"

mimetypes.add_type("application/wasm", ".wasm")
mimetypes.add_type("text/javascript", ".js")
mimetypes.add_type("text/javascript", ".mjs")
mimetypes.add_type("application/json", ".json")

NO_CACHE_FILES = {
    "index.html",
    "flutter.js",
    "flutter_bootstrap.js",
    "flutter_service_worker.js",
    "version.json",
    "manifest.json",
    "main.dart.js",
    "main.dart.mjs",
    "main.dart.wasm",
}

HASHED_NAME = re.compile(r"[.\-_][0-9a-f]{8,}\.[A-Za-z0-9]+$")

API_FILES = {
    "/api/documents": ("documents.json", []),
    "/api/folders": ("folders.json", []),
    "/api/settings": ("settings.json", {}),
    "/api/bookmarks": ("bookmarks.json", []),
    "/api/summaries": ("summaries.json", []),
    "/api/ai-chats": ("ai-chats.json", []),
}

DATA_LOCK = threading.Lock()


def health_payload():
    """A tiny liveness response that does not depend on ``web/``.

    The server can run headless — sync API only, no web bundle — for a
    self-hosted instance that is only ever reached by the native apps. In that
    mode there is no ``web/version.json`` to probe, so ``/healthz`` is what a
    supervisor (and ``restart-sepia.sh``) checks instead.
    """
    return {
        "ok": True,
        "version": VERSION,
        "legacy_timezone": LEGACY_TIMEZONE or str(legacy_timezone()),
        "cli_enabled": server_config()["cliEnabled"],
        "authentication": bool(TOKEN),
        "service": "sepia-sync",
        "api": sorted(API_FILES),
        # Clients may send a single changed record only when this capability
        # is advertised. Older servers replaced the whole collection on PUT,
        # so assuming merge support could erase every omitted document.
        "write_modes": ["replace", "merge"],
        "tts_enabled": server_config()["ttsEnabled"],
        "serves_web": os.path.isfile(os.path.join(WEB_DIR, "index.html")),
        # Remote self-update (POST /api/server-update, admin only). Older
        # servers lack this key, which is how the app knows they need one
        # last manual update before they can update themselves.
        "self_update": True,
        # Remote update additionally requires SEPIA_TOKEN (see
        # _authorized_update); the app uses this to block the button and
        # explain why instead of letting the request fail.
        "self_update_enabled": bool(TOKEN),
        "update_pending": os.path.exists(_update_marker_path(_script_path())),
        # Which optional auxiliaries sit next to this script and
        # whether this script can still call them (see AUXILIARY_API).
        "auxiliaries": _auxiliary_status(),
    }


def _not_modified(if_modified_since, mtime):
    if not if_modified_since:
        return False
    try:
        cached = parsedate_to_datetime(if_modified_since)
    except (TypeError, ValueError):
        return False
    if cached is None:
        return False
    if cached.tzinfo is None:
        cached = cached.replace(tzinfo=timezone.utc)
    return int(mtime) <= int(cached.timestamp())


def _data_path(filename):
    return os.path.join(DATA_DIR, filename)


def _read_json(filename, default, strict=False):
    path = _data_path(filename)
    if not os.path.exists(path):
        return default
    try:
        with open(path, "r", encoding="utf-8") as handle:
            return json.load(handle)
    except (json.JSONDecodeError, OSError) as error:
        if strict:
            raise CliError("cannot read library data; restore or repair " + filename, 500) from error
        return default


def _write_json_atomic(filename, value):
    os.makedirs(DATA_DIR, exist_ok=True)
    path = _data_path(filename)
    tmp_path = f"{path}.{os.getpid()}.{threading.get_ident()}.tmp"
    try:
        with open(tmp_path, "w", encoding="utf-8") as handle:
            json.dump(value, handle, ensure_ascii=False)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp_path, path)
    finally:
        try:
            os.unlink(tmp_path)
        except FileNotFoundError:
            pass


def _record_time(record, key="updatedAt"):
    raw = record.get(key)
    if not isinstance(raw, str):
        return datetime.min.replace(tzinfo=timezone.utc)
    try:
        parsed = datetime.fromisoformat(raw.replace("Z", "+00:00"))
    except ValueError:
        return datetime.min.replace(tzinfo=timezone.utc)
    if parsed.tzinfo is None:
        return parsed.replace(tzinfo=legacy_timezone())
    return parsed.astimezone(timezone.utc)


def _incoming_wins(incoming, current):
    incoming_time = _record_time(incoming)
    current_time = _record_time(current)
    if incoming_time != current_time:
        return incoming_time > current_time
    return incoming.get("deletedAt") is not None and current.get("deletedAt") is None


def _merge_chat_records(current, incoming):
    """Union two copies of one AI chat instead of last-writer-wins.

    Two devices asking questions offline both keep their messages
    (union by message id, oldest first) and their context attachments
    (union by document). A tombstone at least as new as the live copy
    wins whole, so deletion is never resurrected by merging; a live
    copy strictly newer than the tombstone was recreated after the
    deletion and wins — but only its post-deletion content: messages
    and attachments dated at or before ``deletedAt`` are filtered out,
    because a stale device can carry the pre-deletion conversation in
    a copy whose ``updatedAt`` moved past the tombstone for an
    unrelated reason, and winning whole would resurrect exactly what
    was deleted. Returns None when the records are not chat-shaped,
    leaving the generic rule in charge.
    """
    if not isinstance(current.get("messages"), list) or not isinstance(
        incoming.get("messages"), list
    ):
        return None
    current_deleted = current.get("deletedAt") is not None
    incoming_deleted = incoming.get("deletedAt") is not None
    if current_deleted or incoming_deleted:
        if current_deleted and incoming_deleted:
            return incoming if _incoming_wins(incoming, current) else current
        deleted, live = (current, incoming) if current_deleted else (incoming, current)
        if _record_time(live) <= _record_time(deleted):
            return deleted
        deleted_at = _record_time(deleted, "deletedAt")
        if deleted_at == datetime.min.replace(tzinfo=timezone.utc):
            deleted_at = _record_time(deleted)
        revived = dict(live)
        revived["messages"] = [
            message
            for message in live["messages"]
            if isinstance(message, dict)
            and _record_time(message, "createdAt") > deleted_at
        ]
        if isinstance(live.get("contextAttachments"), list):
            revived["contextAttachments"] = [
                attachment
                for attachment in live["contextAttachments"]
                if isinstance(attachment, dict)
                and _record_time(attachment, "attachedAt") > deleted_at
            ]
        return revived
    messages = {}
    for message in [*current["messages"], *incoming["messages"]]:
        if isinstance(message, dict) and isinstance(message.get("id"), str):
            messages.setdefault(message["id"], message)
    attachments = {}
    for attachment in [
        *(current.get("contextAttachments") or []),
        *(incoming.get("contextAttachments") or []),
    ]:
        if isinstance(attachment, dict) and isinstance(
            attachment.get("documentId"), str
        ):
            previous = attachments.get(attachment["documentId"])
            if previous is None or _record_time(
                attachment, "attachedAt"
            ) > _record_time(previous, "attachedAt"):
                attachments[attachment["documentId"]] = attachment
    newest = incoming if _record_time(incoming) >= _record_time(current) else current
    merged = dict(newest)
    merged["messages"] = sorted(
        messages.values(),
        key=lambda message: (_record_time(message, "createdAt"), message["id"]),
    )
    merged["contextAttachments"] = sorted(
        attachments.values(),
        key=lambda attachment: _record_time(attachment, "attachedAt"),
    )
    created = [
        _record_time(record, "createdAt")
        for record in (current, incoming)
        if isinstance(record.get("createdAt"), str)
    ]
    if created:
        oldest = current if _record_time(current, "createdAt") <= _record_time(
            incoming, "createdAt"
        ) else incoming
        merged["createdAt"] = oldest["createdAt"]
    return merged


def merge_records(existing, incoming, *, purge_before=None):
    """Merge sync collections by id, keeping the newest record atomically.

    AI chats are the exception: their copies union (see
    _merge_chat_records) so offline questions from two devices both
    survive, with deletion still winning. When ``purge_before`` is set,
    tombstones older than that UTC cutoff are dropped so expired
    deletions do not trigger an infinite re-upload loop with clients.
    """
    if not isinstance(existing, list) or not isinstance(incoming, list):
        raise ValueError("merge payload must be a list")

    by_id = {}
    order = []
    for record in [*existing, *incoming]:
        if not isinstance(record, dict) or not isinstance(record.get("id"), str):
            raise ValueError("every record must be an object with a string id")
        record_id = record["id"]
        current = by_id.get(record_id)
        if current is None:
            order.append(record_id)
            by_id[record_id] = record
        else:
            chat_merged = _merge_chat_records(current, record)
            if chat_merged is not None:
                by_id[record_id] = chat_merged
            elif _incoming_wins(record, current):
                by_id[record_id] = record
    merged = [by_id[record_id] for record_id in order]
    if purge_before is not None:
        kept = []
        for record in merged:
            if record.get("deletedAt") is not None:
                deleted_at = _record_time(record, "deletedAt")
                if deleted_at == datetime.min.replace(tzinfo=timezone.utc):
                    deleted_at = _record_time(record)
                if deleted_at < purge_before:
                    continue
            kept.append(record)
        return kept
    return merged


def merge_settings(existing, incoming):
    """Keep the newer of two settings blobs by ``settingsUpdatedAt``.

    Settings are a single object, not a collection, so :func:`merge_records`
    does not apply. Without this, an out-of-order or stale PUT from one device
    silently overwrites a newer copy another device already pushed. When
    neither side carries a comparable timestamp the incoming write wins, which
    is the plain last-writer behaviour this had before.
    """
    if not isinstance(existing, dict) or not isinstance(incoming, dict):
        return incoming
    has_existing = isinstance(existing.get("settingsUpdatedAt"), str)
    has_incoming = isinstance(incoming.get("settingsUpdatedAt"), str)
    if not has_existing:
        return incoming
    if not has_incoming:
        return existing
    incoming_time = _record_time(incoming, "settingsUpdatedAt")
    existing_time = _record_time(existing, "settingsUpdatedAt")
    return incoming if incoming_time > existing_time else existing


# Optional terminal gateway; configuration lives outside synced reader settings.
def server_config():
    config = _read_json("server-config.json", {})
    return {"cliEnabled": config.get("cliEnabled") is True,
            "ttsEnabled": config.get("ttsEnabled", os.environ.get("SEPIA_TTS_ENABLED") == "1") is True}


def configure_cli(enabled):
    config = server_config()
    config["cliEnabled"] = bool(enabled)
    _write_json_atomic("server-config.json", config)


def _auxiliary_compatible(name, module):
    api = getattr(module, "API_VERSION", None)
    if not isinstance(api, int) or isinstance(api, bool):
        api = 0  # Unmarked bundle: the legacy interface.
    return AUXILIARY_API_MINIMUM[name] <= api <= AUXILIARY_API[name]


_auxiliary_status_cache = {}


def _auxiliary_api_from_source(path):
    """The API_VERSION a bundle file declares, read without running it.

    Returns (api, readable): api is the integer literal assigned at
    top level, or None for a legacy bundle with no marker;
    readable is False when the file cannot even be parsed, which
    is a present-but-broken bundle, not an absent one.
    """
    try:
        with open(path, "r", encoding="utf-8") as handle:
            tree = ast.parse(handle.read(), filename=path)
    except (OSError, SyntaxError, UnicodeDecodeError):
        return None, False
    # The last top-level assignment is the one Python would keep:
    # a bundle that assigns API_VERSION twice (a generated header
    # corrected further down, say) must report the value the
    # module would actually carry, not the first one seen. An
    # annotation without a value assigns nothing.
    found = None
    for node in tree.body:
        targets = []
        value = None
        if isinstance(node, ast.Assign):
            targets, value = node.targets, node.value
        elif isinstance(node, ast.AnnAssign):
            targets, value = [node.target], node.value
        if value is None:
            continue
        if not any(isinstance(t, ast.Name) and t.id == "API_VERSION"
                   for t in targets):
            continue
        if isinstance(value, ast.Constant) and isinstance(value.value, int) \
                and not isinstance(value.value, bool):
            found = (value.value, True)
        else:
            # A marker that is not a plain integer cannot be read
            # without importing; report it as unreadable rather
            # than guessing compatibility.
            found = (None, False)
    return found if found is not None else (None, True)


def _auxiliary_status():
    """Presence/interface of each optional auxiliary, for /healthz.

    Never imports the bundles: /healthz is the update watchdog's
    liveness probe, and a bundle whose import hangs or explodes
    must not take a healthy sync server's health (and the update
    that just landed) down with it. The declared API_VERSION is
    read from the source next to this script, cached by mtime; a
    bundle already imported for real TTS work reports the loaded
    module instead. A present but unparseable bundle reads as
    present and incompatible — the old import-based check called
    it absent, so the update warning never fired for exactly the
    broken-bundle case it exists for.
    """
    status = {}
    for name in AUXILIARY_API:
        loaded = sys.modules.get(name)
        if loaded is not None:
            api = getattr(loaded, "API_VERSION", None)
            if not isinstance(api, int) or isinstance(api, bool):
                api = None
            status[name] = {
                "present": True,
                "api": api,
                "compatible": _auxiliary_compatible(name, loaded),
            }
            continue
        path = os.path.join(BASE_DIR, name + ".py")
        if not os.path.isfile(path):
            try:
                spec = importlib.util.find_spec(name)
            except Exception:
                spec = None
            path = spec.origin if spec is not None else None
        if not path or not os.path.isfile(path):
            status[name] = {"present": False, "api": None,
                            "compatible": False}
            continue
        try:
            stamp = (path, os.path.getmtime(path), os.path.getsize(path))
        except OSError:
            stamp = None
        cached = _auxiliary_status_cache.get(name)
        if stamp is not None and cached is not None and cached[0] == stamp:
            status[name] = dict(cached[1])
            continue
        api, readable = _auxiliary_api_from_source(path)
        entry = {
            "present": True,
            "api": api,
            "compatible": readable and AUXILIARY_API_MINIMUM[name]
            <= (api if api is not None else 0) <= AUXILIARY_API[name],
        }
        if stamp is not None:
            _auxiliary_status_cache[name] = (stamp, entry)
        status[name] = dict(entry)
    return status


def tts_backend():
    try:
        import server_tts
    except Exception:
        return None
    return server_tts if _auxiliary_compatible("server_tts", server_tts) else None


def tts_manager():
    try:
        import tts_manager as module
    except Exception:
        return None
    if not _auxiliary_compatible("tts_manager", module):
        return None
    return module.manager(DATA_DIR)


def tts_source():
    manager = tts_manager()
    if manager is None:
        return None, os.environ.get("SEPIA_TTS_MODEL_DIR", "")
    manager.load_runtime()
    return manager.resolve()


def tts_capabilities():
    backend = tts_backend()
    if backend is None:
        aux = _auxiliary_status()["server_tts"]
        reason = ("incompatible-runtime"
                  if aux["present"] and not aux["compatible"]
                  else "missing-runtime")
        return {"enabled": False, "available": False, "reason": reason, "voices": []}
    model, directory = tts_source()
    if model is None:  # Also supports the optional backend from older bundles.
        return backend.capabilities(directory, server_config()["ttsEnabled"])
    return backend.capabilities(directory, server_config()["ttsEnabled"], model=model)


class CliError(ValueError):
    def __init__(self, message, status=400):
        super().__init__(message)
        self.status = status


def cli_operation(payload):
    """Execute one library operation under DATA_LOCK, sharing sync tombstones.

    Paths address library records, never paths on the server filesystem.
    Edits carry an optimistic revision to avoid clobbering a concurrent save.
    """
    if not isinstance(payload, dict):
        raise CliError("expected an object")
    command = payload.get("command", "ls")
    path = payload.get("path", "/")
    if not isinstance(path, str):
        raise CliError("path must be a string")
    docs = canonical_payload(_read_json("documents.json", [], strict=True))
    folders = canonical_payload(_read_json("folders.json", [], strict=True))
    if not isinstance(docs, list) or not isinstance(folders, list) or not all(
        isinstance(r, dict) and isinstance(r.get("id"), str) for r in docs + folders
    ):
        raise CliError("invalid library schema; repair the data before editing", 500)
    live_folders = [f for f in folders if not f.get("deletedAt")]
    live_docs = [d for d in docs if not d.get("deletedAt")]
    if not all(isinstance(f.get("name"), str) for f in live_folders) or not all(
        isinstance(d.get("title"), str) and isinstance(d.get("content"), str)
        and isinstance(d.get("extension", "md"), str) for d in live_docs
    ):
        raise CliError("invalid library schema; repair the data before editing", 500)

    def name(record):
        return record["name"] if "name" in record else record["title"] + "." + record.get("extension", "md")

    def resolve(value, folder_only=False):
        if not isinstance(value, str) or not value.startswith("/"):
            raise CliError("use an absolute library path")
        parts = [part for part in value.split("/") if part and part != "."]
        if any(part == ".." for part in parts):
            raise CliError("parent traversal must be normalized by the client")
        parent = None
        found = None
        for index, part in enumerate(parts):
            candidates = [f for f in live_folders if f.get("parentId") == parent and name(f) == part]
            if index == len(parts) - 1 and not folder_only:
                candidates += [d for d in live_docs if d.get("folderId") == parent and name(d) == part]
            if len(candidates) != 1:
                raise CliError("path not found or ambiguous: " + value, 404 if not candidates else 409)
            found = candidates[0]
            parent = found["id"]
        return found

    def destination(value):
        if not isinstance(value, str) or not value.startswith("/"):
            raise CliError("destination must be an absolute library path")
        parent_path, _, leaf = value.rstrip("/").rpartition("/")
        if not leaf or leaf in (".", "..") or any(ord(c) < 32 for c in leaf):
            raise CliError("invalid name")
        parent_record = resolve(parent_path or "/", folder_only=True)
        return parent_record["id"] if parent_record else None, leaf

    def ensure_free(parent, leaf, exclude=None):
        matches = [f for f in live_folders if f.get("parentId") == parent]
        matches += [d for d in live_docs if d.get("folderId") == parent]
        if any(name(r) == leaf and r["id"] != exclude for r in matches):
            raise CliError("destination already exists", 409)

    def document_name(leaf):
        title, ext = os.path.splitext(leaf)
        if not ext:
            return leaf, "md"
        if ext.lower() not in TEXT_EXTENSIONS:
            raise CliError("unsupported text file extension")
        return title, ext[1:].lower()

    if command in ("ls", "tree"):
        folder = resolve(path, folder_only=True)
        parent = folder["id"] if folder else None
        if command == "tree":
            return {"folders": live_folders, "documents": [
                {k: v for k, v in d.items() if k != "content"} for d in live_docs
            ]}
        return {"entries": sorted([
            {"name": name(f), "type": "folder", "id": f["id"]}
            for f in live_folders if f.get("parentId") == parent
        ] + [
            {"name": name(d), "type": "file", "id": d["id"],
             "bytes": len(d.get("content", "").encode("utf-8")), "updatedAt": d.get("updatedAt")}
            for d in live_docs if d.get("folderId") == parent
        ], key=lambda e: (e["type"] != "folder", e["name"].casefold()))}
    if command == "get":
        record = resolve(path)
        if record is None or "content" not in record:
            raise CliError("expected a file")
        return record
    now = mutation_time(docs + folders)
    if command == "mkdir":
        parent, leaf = destination(path)
        ensure_free(parent, leaf)
        record = {"id": str(uuid.uuid4()), "name": leaf, "parentId": parent,
                  "createdAt": now, "updatedAt": now}
        folders.append(record)
        _write_json_atomic("folders.json", folders)
        return record
    if command == "put":
        parent, leaf = destination(path)
        title, ext = document_name(leaf)
        # An extension-less upload is stored as .md, just like app-created documents.
        leaf = title + "." + ext
        content = payload.get("content")
        if not isinstance(content, str) or len(content.encode("utf-8")) > 5 * 1024 * 1024 or "\x00" in content:
            raise CliError("expected UTF-8 text up to 5 MB")
        candidates = [d for d in live_docs if d.get("folderId") == parent and name(d) == leaf]
        if len(candidates) > 1:
            raise CliError("ambiguous file name", 409)
        record = candidates[0] if candidates else None
        ensure_free(parent, leaf, record["id"] if record else None)
        if record:
            if payload.get("expectedUpdatedAt") != record.get("updatedAt"):
                raise CliError("file changed; fetch it again before overwriting", 409)
            record.update(content=content, updatedAt=now)
        else:
            if payload.get("expectedUpdatedAt") is not None:
                raise CliError("file was deleted; fetch the library again", 409)
            record = {"id": str(uuid.uuid4()), "title": title, "extension": ext,
                      "content": content, "folderId": parent, "createdAt": now,
                      "updatedAt": now, "isFavorite": False}
            docs.append(record)
        _write_json_atomic("documents.json", docs)
        return {k: v for k, v in record.items() if k != "content"}
    if command == "mv":
        record = resolve(path)
        if record is None:
            raise CliError("cannot move root")
        parent, leaf = destination(payload.get("destination"))
        if "name" in record:
            ancestor = parent
            seen = set()
            by_id = {f["id"]: f for f in live_folders}
            while ancestor is not None:
                if ancestor == record["id"] or ancestor in seen:
                    raise CliError("cannot move a folder inside itself")
                seen.add(ancestor)
                ancestor = by_id.get(ancestor, {}).get("parentId")
            ensure_free(parent, leaf, record["id"])
            record.update(name=leaf, parentId=parent, updatedAt=now)
            _write_json_atomic("folders.json", folders)
        else:
            title, ext = document_name(leaf)
            ensure_free(parent, title + "." + ext, record["id"])
            record.update(title=title, extension=ext, folderId=parent, updatedAt=now)
            _write_json_atomic("documents.json", docs)
        return {"ok": True}
    if command == "rm":
        record = resolve(path)
        if record is None:
            raise CliError("cannot delete root")
        deleted_folders = set()
        if "name" in record:
            deleted_folders.add(record["id"])
            while True:
                children = {f["id"] for f in live_folders if f.get("parentId") in deleted_folders}
                if children <= deleted_folders:
                    break
                deleted_folders |= children
            contained = [d for d in live_docs if d.get("folderId") in deleted_folders]
            if (contained or len(deleted_folders) > 1) and payload.get("recursive") is not True:
                raise CliError("folder is not empty; use rm -r")
            removed_docs = contained
        else:
            removed_docs = [record]
        removed_ids = {d["id"] for d in removed_docs}
        bookmarks = canonical_payload(_read_json("bookmarks.json", [], strict=True))
        summaries = canonical_payload(_read_json("summaries.json", [], strict=True))
        chats = canonical_payload(_read_json("ai-chats.json", [], strict=True))
        if not isinstance(bookmarks, list) or not all(isinstance(b, dict) for b in bookmarks):
            raise CliError("invalid bookmark data", 500)
        if not isinstance(summaries, list) or not all(isinstance(s, dict) for s in summaries):
            raise CliError("invalid summary data", 500)
        if not isinstance(chats, list) or not all(isinstance(c, dict) for c in chats):
            raise CliError("invalid AI chat data", 500)
        # The tombstone stamp must outrank every collection it deletes
        # from — including a summary/chat whose updatedAt sits in the
        # future (fast device clock) — or the merge resurrects it.
        now = mutation_time(docs + folders + bookmarks + summaries + chats)
        for f in live_folders:
            if f["id"] in deleted_folders:
                f.update(updatedAt=now, deletedAt=now)
        for d in removed_docs:
            d.update(content="", updatedAt=now, deletedAt=now)
        for b in bookmarks:
            if b.get("documentId") in removed_ids:
                b.update(updatedAt=now, deletedAt=now)
        # A deleted document's summary and AI chat die with it, exactly
        # as when the app deletes it: leaving them live would keep the
        # deleted text/conversation syncing forever. Their record id is
        # the document id; match documentId too for older shapes. Like
        # the app's tombstones, they carry no body.
        deleted_summaries = 0
        for s in summaries:
            if s.get("documentId") in removed_ids or s.get("id") in removed_ids:
                s.update(text="", updatedAt=now, deletedAt=now)
                deleted_summaries += 1
        deleted_chats = 0
        for c in chats:
            if c.get("documentId") in removed_ids or c.get("id") in removed_ids:
                c.update(messages=[], contextAttachments=[],
                         updatedAt=now, deletedAt=now)
                deleted_chats += 1
        _write_json_atomic("summaries.json", summaries)
        _write_json_atomic("ai-chats.json", chats)
        _write_json_atomic("bookmarks.json", bookmarks)
        _write_json_atomic("documents.json", docs)
        _write_json_atomic("folders.json", folders)
        return {"deletedFiles": len(removed_docs),
                "deletedFolders": len(deleted_folders),
                "deletedSummaries": deleted_summaries,
                "deletedChats": deleted_chats}
    raise CliError("unknown command")


TEXT_EXTENSIONS = {".md", ".markdown", ".txt", ".text", ".json", ".yaml", ".yml", ".html", ".htm",
                   ".css", ".js", ".ts", ".py", ".dart", ".sh", ".sql", ".xml", ".csv",
                   ".toml", ".ini", ".log", ".rs", ".go", ".java", ".kt", ".swift", ".c", ".cpp", ".h"}


# ---------------------------------------------------------------------------
# Remote self-update.
#
# The app can ask an admin-authenticated server to update itself to a newer
# official release, so the owner never needs SSH just to bump the sync
# server. The trust rules are strict because this endpoint replaces code:
#
# * A valid SEPIA_TOKEN is always required, even from loopback: behind a
#   local reverse proxy every remote caller arrives as loopback, so
#   loopback must never count as admin for replacing code. With no token
#   configured the endpoint is refused outright.
# * The client never supplies a URL or code. It may name a target version,
#   validated as plain ``x.y.z`` and required to be newer than the running
#   one (no downgrades; the running one may be a prerelease such as
#   ``3.0.0-beta.1``, which the stable ``3.0.0`` succeeds); the download
#   URLs are built here, always pointing at the official repository's
#   GitHub release assets.
# * Every asset is verified against the release's SHA256SUMS.txt before
#   anything on disk changes, and the new script must compile and declare
#   the expected VERSION.
# * The current script (and web/ bundle, when served) is backed up, the
#   swap is atomic, and the process re-execs itself with the same argv,
#   environment and working directory. Data files are never touched.
# * Rollback is a watchdog: before re-exec, a detached copy of the *old*
#   script is spawned with ``--update-watchdog``. It polls /healthz on
#   the effective bind host recorded in the marker; if the new version
#   does not answer healthy within the timeout (crash, hang, bad bind —
#   with or without a supervisor restarting it), the watchdog restores
#   the backup script and web bundle, stops the broken process (only
#   with identity confirmed, including a supervisor-restarted PID), and
#   starts the old version again if nothing else already did. It
#   re-reads the marker before confirming/reverting/removing, so a
#   watchdog that outlived its window never touches a newer update.
#   Running the watchdog from the old code is the point: it is the last
#   version known to work.
# * One updater at a time across processes: an flock() held on an open
#   fd for the whole update (no mtime stealing); the fd is O_CLOEXEC,
#   so the re-exec drops it exactly as the new image starts.
# * A death in the middle of the web swap must not lose the bundle for
#   good: startup (and the next update, under the flock) restores a
#   missing web/ from the pending marker's backup/staging or from
#   updater-made siblings, and an install with bundle leftovers but no
#   usable web/ refuses to update instead of silently going headless.
# * The restart is scheduled only after the 202 response is written,
#   so the exec cannot cut it at a proxy; the app likewise treats a
#   POST timeout/502/504 without a server error body as "maybe
#   updating" and waits for the new version instead of failing.
# ---------------------------------------------------------------------------

UPDATE_REPOSITORY = "elias001011/sepia-reader"
# A target version is always a plain stable ``x.y.z`` release. The
# version being updated *from* may carry a prerelease suffix (a beta
# server updating to the stable release, or to the next beta's
# stable successor): it appears as ``current``/marker ``from`` and in
# backup sibling names, and must parse and compare instead of
# refusing every update a beta install is offered.
_UPDATE_VERSION_RE = re.compile(r"\d+\.\d+\.\d+")
_UPDATE_FROM_VERSION_RE = re.compile(
    r"\d+\.\d+\.\d+(?:-(?:alpha|beta|rc)(?:\.\d+)?)?"
)
_UPDATE_LOCK = threading.Lock()
_UPDATE_HOSTS = {
    "github.com",
    "api.github.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
}
_MAX_SCRIPT_BYTES = 5 * 1024 * 1024
_MAX_WEB_BYTES = 256 * 1024 * 1024
_MAX_SUMS_BYTES = 1024 * 1024
_WATCHDOG_TIMEOUT = 90.0
_WATCHDOG_POLL = 1.0
# How long a pending-update marker / update lock counts as "an update is
# still settling" (watchdog window plus slack). Older than this, the
# watchdog is presumed dead and a new update may proceed.
_UPDATE_PENDING_WINDOW = 300.0
_MAX_WEB_MEMBERS = 10000
_DOWNLOAD_DEADLINE = 600.0
# /healthz answers a few hundred bytes; the watchdog never reads more
# than this from whatever happens to be listening on the port.
_MAX_HEALTH_BYTES = 64 * 1024
# The flock fd of a successful update, kept open until the re-exec
# (see perform_server_update). None when no update is restarting.
_HELD_UPDATE_FILE_LOCK = None


def _script_path():
    # realpath: replacing a symlink would orphan the real file the
    # supervisor actually runs.
    return os.path.realpath(os.path.abspath(__file__))


def _update_marker_path(script):
    return script + ".update.json"


def _version_tuple(version):
    """Comparable key for a version, prerelease suffix included.

    Semver order: ``3.0.0-beta.1`` < ``3.0.0-beta.2`` < ``3.0.0``,
    numeric prerelease identifiers compare numerically and sort
    before alphanumeric ones.
    """
    if not isinstance(version, str) or not _UPDATE_FROM_VERSION_RE.fullmatch(
        version
    ):
        raise CliError("invalid version", 400)
    core, dash, prerelease = version.partition("-")
    numbers = tuple(int(part) for part in core.split("."))
    if not dash:
        return (*numbers, 1, ())
    identifiers = tuple(
        (0, int(part), "") if part.isdigit() else (1, 0, part)
        for part in prerelease.split(".")
    )
    return (*numbers, 0, identifiers)


def _stable_version_tuple(version):
    """Like _version_tuple, but only a plain stable ``x.y.z`` target."""
    if not isinstance(version, str) or not _UPDATE_VERSION_RE.fullmatch(version):
        raise CliError("invalid version", 400)
    return _version_tuple(version)


class _UpdateRedirectHandler(urllib.request.HTTPRedirectHandler):
    """Follow redirects only within the official download hosts.

    Validating only the final URL is too late: the request to a hostile
    intermediate host has already happened by then. Every hop must stay
    HTTPS on an allowed host.
    """

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        target = urllib.parse.urlsplit(newurl)
        if target.scheme != "https" or target.hostname not in _UPDATE_HOSTS:
            raise CliError("refused redirect to unexpected host", 502)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _fetch_bytes(url, max_bytes, timeout=60, deadline=_DOWNLOAD_DEADLINE,
                 opener=None, now=time.monotonic, digest=None):
    """Download from GitHub only, with size and total-time caps.

    The socket timeout alone does not bound a slow-drip response, so the
    whole download also has a deadline. When ``digest`` (a hashlib
    object) is given it is updated chunk by chunk as bytes arrive, so
    verifying a large asset needs no second pass over it in memory.
    """
    initial = urllib.parse.urlsplit(url)
    if initial.scheme != "https" or initial.hostname not in _UPDATE_HOSTS:
        raise CliError("refused download from unexpected host", 502)
    request = urllib.request.Request(
        url,
        headers={
            "User-Agent": "SepiaServer/" + VERSION,
            "Accept": "application/octet-stream",
        },
    )
    open_url = opener or urllib.request.build_opener(
        _UpdateRedirectHandler()
    ).open
    started = now()
    try:
        with open_url(request, timeout=timeout) as response:
            final = urllib.parse.urlsplit(response.geturl())
            if final.scheme != "https" or final.hostname not in _UPDATE_HOSTS:
                raise CliError("refused download from unexpected host", 502)
            chunks = []
            total = 0
            while True:
                if now() - started > deadline:
                    raise CliError("download took too long", 502)
                chunk = response.read(65536)
                if not chunk:
                    break
                total += len(chunk)
                if total > max_bytes:
                    raise CliError(
                        "downloaded file is larger than expected", 502
                    )
                if digest is not None:
                    digest.update(chunk)
                chunks.append(chunk)
            data = b"".join(chunks)
    except CliError:
        raise
    except (urllib.error.URLError, OSError, ValueError) as error:
        raise CliError(f"download failed: {error}", 502) from error
    return data


def _release_asset_url(version, name):
    return (
        f"https://github.com/{UPDATE_REPOSITORY}/releases/download/"
        f"v{version}/{name}"
    )


def _latest_release_version(fetch):
    data = fetch(
        f"https://api.github.com/repos/{UPDATE_REPOSITORY}/releases/latest",
        _MAX_SUMS_BYTES,
    )
    try:
        tag = json.loads(data.decode("utf-8"))["tag_name"]
    except (ValueError, KeyError, TypeError, UnicodeDecodeError) as error:
        raise CliError("could not read the latest release", 502) from error
    version = tag[1:] if isinstance(tag, str) and tag.startswith("v") else tag
    _stable_version_tuple(version)
    return version


def _parse_sha256sums(text):
    sums = {}
    for line in text.splitlines():
        match = re.match(r"^([0-9a-fA-F]{64})\s+\*?(\S+)$", line.strip())
        if match:
            if match.group(2) in sums:
                # Two checksums for one asset is ambiguous; never guess
                # which one the release meant.
                raise CliError(
                    f"duplicate checksum for {match.group(2)}", 502
                )
            sums[match.group(2)] = match.group(1).lower()
    return sums


def _verified_asset(version, name, sums, fetch, max_bytes):
    expected = sums.get(name)
    if expected is None:
        raise CliError(f"release has no checksum for {name}", 502)
    if fetch is _fetch_bytes:
        # Hash while downloading instead of re-reading the whole
        # asset (up to _MAX_WEB_BYTES) from memory afterwards.
        hasher = hashlib.sha256()
        data = fetch(_release_asset_url(version, name), max_bytes,
                     digest=hasher)
        digest = hasher.hexdigest()
    else:
        data = fetch(_release_asset_url(version, name), max_bytes)
        digest = hashlib.sha256(data).hexdigest()
    if not hmac.compare_digest(digest, expected):
        raise CliError(f"checksum mismatch for {name}; nothing was changed", 502)
    return data


def _probe_writable(directory):
    probe = os.path.join(directory, f".sepia-update-probe-{os.getpid()}")
    try:
        with open(probe, "wb") as handle:
            handle.write(b"ok")
        os.unlink(probe)
    except OSError as error:
        raise CliError(
            f"server directory is not writable ({directory}); "
            "update manually or fix its permissions",
            503,
        ) from error


def _extract_web_bundle(data, staging):
    """Extract the web tarball into ``staging``, refusing anything odd.

    Members are written by hand instead of extractall: absolute paths,
    ``..`` traversal, links and device files are all rejected, and the
    total extracted size is capped, so a hostile or corrupted bundle
    cannot write outside the staging directory.
    """
    if os.path.lexists(staging):
        if os.path.islink(staging) or not os.path.isdir(staging):
            raise CliError(
                f"update staging path {staging} is not a directory; "
                "remove it manually and try again",
                503,
            )
        shutil.rmtree(staging)
    os.makedirs(staging)
    total = 0
    members = 0
    # Directory modes are applied after extraction, deepest first: a
    # read-only directory in the bundle must not block writing its own
    # children, and the modes must survive at all — files created by
    # hand inherit the process umask, so under umask 077 the swapped-in
    # bundle would be unreadable to a proxy running as another user.
    # setuid/setgid bits from the tar are never honored.
    dir_modes = []
    try:
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as bundle:
            for member in bundle:
                members += 1
                if members > _MAX_WEB_MEMBERS:
                    raise CliError("web bundle has too many files", 502)
                name = posixpath.normpath(member.name)
                if (
                    name.startswith("/")
                    or name == ".."
                    or name.startswith("../")
                    or member.issym()
                    or member.islnk()
                    or member.isdev()
                ):
                    raise CliError("web bundle contains an unsafe path", 502)
                target = os.path.join(staging, *name.split("/"))
                if member.isdir():
                    os.makedirs(target, exist_ok=True)
                    if name != ".":
                        dir_modes.append((target, member.mode))
                    continue
                if not member.isfile():
                    raise CliError("web bundle contains an unsafe entry", 502)
                total += member.size
                if total > _MAX_WEB_BYTES:
                    raise CliError("web bundle is larger than expected", 502)
                os.makedirs(os.path.dirname(target), exist_ok=True)
                source = bundle.extractfile(member)
                if source is None:
                    raise CliError("web bundle is unreadable", 502)
                with open(target, "wb") as handle:
                    shutil.copyfileobj(source, handle)
                os.chmod(target, (member.mode & 0o1777) or 0o644)
            for target, mode in sorted(
                dir_modes, key=lambda item: item[0].count(os.sep),
                reverse=True,
            ):
                os.chmod(target, (mode & 0o1777) or 0o755)
    except (CliError, tarfile.TarError, OSError, EOFError) as error:
        # A read-only directory mode applied above must not make the
        # staging tree undeletable.
        for target, _mode in dir_modes:
            try:
                os.chmod(target, 0o755)
            except OSError:
                pass
        shutil.rmtree(staging, ignore_errors=True)
        if isinstance(error, CliError):
            raise
        raise CliError(f"web bundle could not be extracted: {error}", 502) from error
    if not os.path.isfile(os.path.join(staging, "index.html")):
        for target, _mode in dir_modes:
            try:
                os.chmod(target, 0o755)
            except OSError:
                pass
        shutil.rmtree(staging, ignore_errors=True)
        raise CliError("web bundle has no index.html", 502)


def _atomic_replace_file(path, data):
    tmp = f"{path}.{os.getpid()}.update-tmp"
    try:
        with open(tmp, "wb") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        try:
            shutil.copymode(path, tmp)
        except OSError:
            pass
        os.replace(tmp, path)
    finally:
        try:
            os.unlink(tmp)
        except FileNotFoundError:
            pass


def _restore_file(backup, path):
    with open(backup, "rb") as handle:
        _atomic_replace_file(path, handle.read())


def _remove_tree(path):
    """Best-effort rmtree that chmods read-only bundle dirs out of the way."""

    def _chmod_and_retry(func, target, _exc_info):
        try:
            os.chmod(target, 0o755)
            func(target)
        except OSError:
            pass

    shutil.rmtree(path, ignore_errors=True, onerror=_chmod_and_retry)


def _spawn_update_watchdog(backup_script, marker_path):
    subprocess.Popen(
        # -u: the operator may have started the server unbuffered; the
        # watchdog (and the re-exec below) must not silently lose that.
        [sys.executable, "-u", backup_script, "--update-watchdog", marker_path],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
        close_fds=True,
    )


_ACTIVE_SERVER = None
_PENDING_RESTART = None
_TTS_MANAGE_LOCK = threading.Lock()


def _exec_restart(script):
    # Wait for any in-flight JSON write to release DATA_LOCK before
    # replacing the process image.
    with DATA_LOCK:
        try:
            os.execv(
                sys.executable,
                [sys.executable, "-u", script, *sys.argv[1:]],
            )
        except OSError as error:
            print(
                f"sepia: update restart failed to exec {script}: {error}; "
                "the old version keeps running and the update watchdog "
                "will roll the update back",
                file=sys.stderr,
                flush=True,
            )


def _schedule_restart(script):
    def restart():
        global _PENDING_RESTART
        # Give the HTTP response a moment to reach the app first. The
        # handler only schedules this after the 202 is written (see
        # _server_update), so this pause is just belt and braces for
        # the proxy in between.
        time.sleep(0.5)
        server = _ACTIVE_SERVER
        if server is not None:
            # Hand the exec off to main() after serve_forever() unblocks and
            # the listening socket is closed, so daemon-thread teardown can
            # never kill the restart before os.execv() runs.
            _PENDING_RESTART = script
            try:
                server.shutdown()
            except OSError:
                pass
            return
        _exec_restart(script)

    thread = threading.Thread(target=restart, daemon=False)
    thread.start()
    return thread


def _pid_start_time(pid):
    """Process start time from /proc (Linux), or None when unavailable.

    Recorded in the update marker so the watchdog can tell the server it
    must stop from an unrelated process that reused the PID.
    """
    try:
        with open(f"/proc/{pid}/stat", "rb") as handle:
            stat = handle.read()
        # Field 22 overall; comm (field 2) may contain spaces/parens, so
        # split after the last closing paren: start_time is then index 19.
        return int(stat.rsplit(b")", 1)[1].split()[19])
    except (OSError, ValueError, IndexError):
        return None


def _acquire_update_file_lock(script):
    """Cross-process update lock next to the script, via flock().

    The threading lock only covers this process; two server processes
    sharing a directory must not update over each other. The lock is an
    flock() on an fd kept open for the whole update: a concurrent
    updater gets 409, and there is no mtime-based stealing window — a
    slow download can no longer look "stale" and have its lock taken
    mid-swap. The kernel releases flock when the owner dies, so a lock
    file left behind by a crashed updater blocks nobody; the file
    itself is therefore never unlinked (unlinking a flock file lets a
    third process create a fresh inode and lock that instead, so two
    updaters could both believe they hold the lock).

    The fd is O_CLOEXEC, which is the re-exec story: the successful
    updater keeps the fd open until exec, exec closes it and drops the
    flock exactly as the new image starts, so the new process is never
    locked out by its previous self — the pending marker, checked
    under the next update's flock, is what refuses updates during the
    watchdog window. The watchdog is spawned with close_fds=True (and
    CLOEXEC would cover it anyway), so it never inherits the lock.

    Without fcntl (Windows, best-effort) this falls back to the old
    O_EXCL file with mtime reclaim; there the marker window and the
    reclaim window coincide, so a successor is refused either way.
    Returns (path, fd, identity) for _release_update_file_lock; fd is
    None only on the fallback path.
    """
    lock_path = script + ".update.lock"
    if fcntl is None:
        for _ in range(2):
            try:
                fd = os.open(
                    lock_path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o644
                )
            except FileExistsError:
                try:
                    age = time.time() - os.lstat(lock_path).st_mtime
                except OSError:
                    continue
                if age < _UPDATE_PENDING_WINDOW:
                    raise CliError("an update is already in progress", 409)
                try:
                    os.unlink(lock_path)
                except OSError:
                    raise CliError("an update is already in progress", 409)
                continue
            except OSError as error:
                raise CliError(
                    f"update lock unavailable: {error}", 503
                ) from error
            try:
                os.write(fd, str(os.getpid()).encode())
                stat = os.fstat(fd)
            finally:
                os.close(fd)
            return lock_path, None, (stat.st_dev, stat.st_ino)
        raise CliError("an update is already in progress", 409)
    try:
        fd = os.open(
            lock_path,
            os.O_CREAT | os.O_RDWR | getattr(os, "O_CLOEXEC", 0),
            0o644,
        )
    except OSError as error:
        raise CliError(f"update lock unavailable: {error}", 503) from error
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError as error:
        os.close(fd)
        if error.errno in (errno.EWOULDBLOCK, errno.EAGAIN, errno.EACCES):
            raise CliError("an update is already in progress", 409) from error
        raise CliError(f"update lock unavailable: {error}", 503) from error
    try:
        # Owner pid for whoever inspects the file; not load-bearing.
        os.ftruncate(fd, 0)
        os.write(fd, str(os.getpid()).encode())
    except OSError:
        pass
    return lock_path, fd, None


def _release_update_file_lock(lock):
    if not lock:
        return
    lock_path, fd, identity = lock
    if fd is not None:
        # Closing drops the flock. The file stays: see acquire.
        try:
            fcntl.flock(fd, fcntl.LOCK_UN)
        except OSError:
            pass
        try:
            os.close(fd)
        except OSError:
            pass
        return
    try:
        stat = os.lstat(lock_path)
        # Fallback path only: remove the lock we created, never a
        # successor's.
        if (stat.st_dev, stat.st_ino) == identity:
            os.unlink(lock_path)
    except OSError:
        pass


def _release_held_update_lock():
    """Drop a successful update's flock without exec'ing.

    Production never calls this — exec closing the CLOEXEC fd is the
    release. It exists so tests (whose restart seam does not exec) and
    embedders can simulate that moment instead of leaking the lock.
    """
    global _HELD_UPDATE_FILE_LOCK
    _release_update_file_lock(_HELD_UPDATE_FILE_LOCK)
    _HELD_UPDATE_FILE_LOCK = None


def _refuse_if_update_pending(script):
    """Refuse while a previous update is still in its watchdog window.

    The new process starts with fresh locks, so without this a second
    update could swap files under the watchdog that is still deciding
    whether the first one is healthy.
    """
    marker_path = _update_marker_path(script)
    if not os.path.exists(marker_path):
        return
    try:
        with open(marker_path, "r", encoding="utf-8") as handle:
            started = json.load(handle).get("started_at")
        age = (
            datetime.now(timezone.utc)
            - datetime.fromisoformat(started)
        ).total_seconds()
    except (OSError, ValueError, TypeError, AttributeError):
        age = None
    if age is None or age < _UPDATE_PENDING_WINDOW:
        raise CliError(
            "a previous update is still being confirmed; try again shortly",
            409,
        )
    _remove_quietly(marker_path)


def _cleanup_old_backups(script, web, keep_backup, keep_web_backup):
    """Keep only the newest backup; older ones just accumulate.

    Best-effort: a cleanup failure must not fail an update that already
    swapped successfully. Paths are compared absolute (realpath): with
    a relative SEPIA_WEB_DIR like ``web``, the fresh backup is
    ``web.bak-<v>`` while listing ``.`` yields ``./web.bak-<v>``, and a
    string comparison would delete the backup just created.
    """

    def sweep(target, keep):
        if not target or not keep:
            return
        directory = os.path.dirname(os.path.abspath(target))
        prefix = os.path.basename(os.path.normpath(target)) + ".bak-"
        keep_real = os.path.realpath(keep)
        try:
            entries = os.listdir(directory)
        except OSError:
            return
        for entry in entries:
            if not entry.startswith(prefix):
                continue
            # Only backups this updater made (``.bak-<version>``, a
            # beta suffix included) are swept. An operator's manual
            # ``web.bak-antes-do-tema`` is theirs; deleting it here
            # destroyed exactly the copy they kept on purpose.
            if not _UPDATE_FROM_VERSION_RE.fullmatch(entry[len(prefix):]):
                continue
            path = os.path.join(directory, entry)
            if os.path.realpath(path) == keep_real:
                continue  # never the backup this update just made
            try:
                if os.path.isdir(path) and not os.path.islink(path):
                    _remove_tree(path)
                else:
                    os.unlink(path)
            except OSError:
                pass

    sweep(script, keep_backup)
    sweep(web, keep_web_backup)


def _swap_back_web(web_dir, web_backup):
    """Rename ``web_backup`` into ``web_dir``'s place, or raise OSError.

    Double rename instead of rmtree-then-rename: the current bundle is
    first moved aside, so a death (or a failed second rename) never
    leaves the install with no ``web/`` at all — the aside copy can be
    renamed back, and startup recovery can still find a bundle.
    """
    if os.path.islink(web_backup) or not os.path.isdir(web_backup):
        raise OSError(f"web backup {web_backup} is not a directory")
    aside = None
    if os.path.lexists(web_dir):
        aside = f"{web_dir}.rollback-{uuid.uuid4().hex[:12]}"
        os.rename(web_dir, aside)
    try:
        os.rename(web_backup, web_dir)
    except BaseException:
        if aside is not None:
            try:
                os.rename(aside, web_dir)
            except OSError:
                pass
        raise
    if aside is not None:
        if os.path.isdir(aside) and not os.path.islink(aside):
            _remove_tree(aside)
        else:
            _remove_quietly(aside)


def _web_sibling_candidates(web):
    """Updater-made ``web.bak-<version>`` / ``web.new-<version>`` siblings.

    Returns (backups, stagings), each a list of (version_tuple, path)
    newest first. Manual names (``web.bak-antes-do-tema``) are not
    updater state and never count as evidence or recovery material.
    """
    directory = os.path.dirname(os.path.abspath(web))
    base = os.path.basename(os.path.normpath(web))
    backups, stagings = [], []
    try:
        entries = os.listdir(directory)
    except OSError:
        return backups, stagings
    for entry in entries:
        for kind, found in ((".bak-", backups), (".new-", stagings)):
            prefix = base + kind
            if entry.startswith(prefix) and _UPDATE_FROM_VERSION_RE.fullmatch(
                entry[len(prefix):]
            ):
                found.append(
                    (_version_tuple(entry[len(prefix):]),
                     os.path.join(directory, entry))
                )
    backups.sort(reverse=True)
    stagings.sort(reverse=True)
    return backups, stagings


def _usable_web_bundle(path):
    return (
        path is not None
        and os.path.isdir(path)
        and not os.path.islink(path)
        and os.path.isfile(os.path.join(path, "index.html"))
    )


def _recover_missing_web(script=None, web_dir=None, lock_held=False):
    """Restore a ``web/`` lost to a death in the middle of the swap.

    The swap renames ``web`` to ``web.bak-<from>`` and then the staging
    bundle into place; a process death between those renames used to
    leave no ``web/`` at all, after which the install looked headless
    forever and every later update skipped the bundle. On startup (and
    at the start of an update, under the update flock) a pending
    marker plus a missing ``web/`` plus a surviving backup/staging
    bundle restores one of them: the backup when this script is the
    version the update came from, the staging bundle when it is the
    version the update went to, either otherwise. Without a usable
    marker, updater-made siblings next to the configured web dir are
    the evidence. The marker is left in place: a live watchdog still
    owns the confirm/rollback decision, and without one it goes stale
    on its own. Returns True when a bundle was restored. Never raises:
    recovery must not stop the sync API from serving.

    Unless the caller already holds it (``lock_held``, the update
    path), recovery takes the update flock first: if another process
    is mid-update, its swap owns these renames and recovery must not
    race it. A dead updater's flock is already gone, so the cases
    above are never blocked by it.
    """
    script = os.path.abspath(script or _script_path())
    file_lock = None
    if not lock_held:
        # Only an existing lock file can mean a live updater (it
        # creates the file before swapping anything), so recovery
        # never creates one just by starting the server.
        lock_path = script + ".update.lock"
        if fcntl is not None and os.path.exists(lock_path):
            try:
                fd = os.open(
                    lock_path,
                    os.O_RDONLY | getattr(os, "O_CLOEXEC", 0),
                )
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError:
                return False
            file_lock = (lock_path, fd, None)
        elif fcntl is None:
            try:
                age = time.time() - os.lstat(lock_path).st_mtime
            except OSError:
                age = None
            if age is not None and age < _UPDATE_PENDING_WINDOW:
                return False
    try:
        marker_path = _update_marker_path(script)
        marker = None
        try:
            with open(marker_path, "r", encoding="utf-8") as handle:
                candidate = json.load(handle)
            if _valid_update_marker(candidate, marker_path):
                marker = candidate
        except (OSError, ValueError):
            marker = None
        if marker is not None and marker.get("web_dir"):
            web = os.path.normpath(marker["web_dir"])
            ordered = []
            backup, staging = marker.get("web_backup"), (
                f"{web}.new-{marker['to']}"
            )
            if VERSION == marker["to"]:
                ordered = [staging, backup]
            else:
                ordered = [backup, staging]
        else:
            # realpath, as in perform_server_update: a symlinked web
            # dir's bundle lives at the target, and so do its siblings.
            web = os.path.realpath(web_dir or WEB_DIR)
            backups, stagings = _web_sibling_candidates(web)
            ordered = [path for _v, path in backups] + [
                path for _v, path in stagings
            ]
        if os.path.isfile(os.path.join(web, "index.html")):
            return False
        if os.path.lexists(web):
            # An empty directory is what a previous start's makedirs
            # left behind; anything with content is the operator's and
            # is not clobbered.
            if os.path.islink(web) or not os.path.isdir(web) or os.listdir(web):
                return False
            os.rmdir(web)
        for path in ordered:
            if _usable_web_bundle(path):
                os.rename(path, web)
                return True
    except Exception:
        return False
    finally:
        _release_update_file_lock(file_lock)
    return False


def perform_server_update(
    target_version=None,
    fetch=None,
    restart=None,
    spawn_watchdog=None,
    script_path=None,
    web_dir=None,
    current_version=None,
    defer_restart=False,
):
    """Download, verify, swap and restart. Raises CliError on refusal.

    ``fetch``/``restart``/``spawn_watchdog`` are seams for tests; in
    production the download is GitHub-only, the restart is an exec of the
    new script with the same argv/environment, and the watchdog is a
    detached copy of the old script.

    ``defer_restart`` leaves scheduling the restart to the caller: the
    HTTP handler must write the 202 before the exec is even scheduled,
    or a proxy in between can cut the response and the app reports a
    failure for an update that is in fact restarting. The caller then
    owns calling ``_schedule_restart`` — including when writing the
    response fails, since the swap and the watchdog already happened.
    """
    global _HELD_UPDATE_FILE_LOCK
    fetch = fetch or _fetch_bytes
    restart = restart or _schedule_restart
    spawn_watchdog = spawn_watchdog or _spawn_update_watchdog
    # Absolute from here on: a relative SEPIA_WEB_DIR must not make the
    # backup cleanup (or the watchdog, whose cwd may differ) compare
    # or resolve paths against the wrong directory. The web dir is also
    # realpath'd, like the script: renaming a symlinked ``web`` aside
    # and a real directory into its place would orphan the target the
    # symlink (and the operator's layout) points at.
    script = os.path.abspath(script_path or _script_path())
    web = os.path.realpath(web_dir or WEB_DIR)
    current = current_version or VERSION
    if not _UPDATE_LOCK.acquire(blocking=False):
        raise CliError("an update is already in progress", 409)
    restarting = False
    file_lock = None
    try:
        file_lock = _acquire_update_file_lock(script)
        _refuse_if_update_pending(script)
        target = target_version or _latest_release_version(fetch)
        if _stable_version_tuple(target) <= _version_tuple(current):
            raise CliError(
                f"version {target} is not newer than the running {current}",
                409,
            )
        # A web/ lost to a death mid-swap is restored first (under the
        # flock, and after the pending-marker refusal above, so no live
        # watchdog is raced): without this the install looks headless
        # and this update would skip the bundle again, forever.
        if not os.path.isfile(os.path.join(web, "index.html")):
            _recover_missing_web(script, web, lock_held=True)
        serves_web = os.path.isfile(os.path.join(web, "index.html"))
        if not serves_web:
            backups, stagings = _web_sibling_candidates(web)
            if backups or stagings:
                # Updater-made bundle siblings prove this install does
                # serve the web, but none was usable enough to restore.
                # Refuse loudly instead of silently going headless.
                evidence = (backups + stagings)[0][1]
                raise CliError(
                    f"web bundle is missing but {evidence} remains; "
                    "restore web/ (or remove the leftover) and try again",
                    503,
                )
        _probe_writable(os.path.dirname(script) or ".")
        if serves_web:
            _probe_writable(os.path.dirname(web) or ".")

        sums = _parse_sha256sums(
            _verified_sums(target, fetch)
        )
        script_name = f"sepia-{target}-server.py"
        script_data = _verified_asset(
            target, script_name, sums, fetch, _MAX_SCRIPT_BYTES
        )
        try:
            source = script_data.decode("utf-8")
        except UnicodeDecodeError as error:
            raise CliError("downloaded server script is not UTF-8", 502) from error
        if not re.search(
            rf'^VERSION = "{re.escape(target)}"$', source, re.MULTILINE
        ):
            raise CliError(
                "downloaded script does not declare the expected version", 502
            )
        try:
            compile(source, script_name, "exec")
        except SyntaxError as error:
            raise CliError(f"downloaded script does not compile: {error}", 502) from error

        staging = None
        if serves_web:
            web_data = _verified_asset(
                target, f"sepia-{target}-web.tar.gz", sums, fetch, _MAX_WEB_BYTES
            )
            staging = f"{web}.new-{target}"
            _extract_web_bundle(web_data, staging)
            # The bundle root takes the old web dir's mode: the tar's
            # entries carry their own modes, but the root is ours, and
            # an operator who made web/ group/other-readable for their
            # proxy must not lose that to the umask on every update.
            try:
                shutil.copymode(web, staging)
            except OSError:
                pass

        backup = f"{script}.bak-{current}"
        web_backup = f"{web}.bak-{current}" if serves_web else None
        marker_path = _update_marker_path(script)
        swapped_web = False
        swapped_script = False
        try:
            for path in (backup, web_backup):
                if path and os.path.islink(path):
                    raise CliError(
                        f"update backup path {path} is a symlink; "
                        "remove it manually and try again",
                        503,
                    )
            if web_backup and os.path.lexists(web_backup) and not os.path.isdir(web_backup):
                raise CliError(
                    f"update backup path {web_backup} is not a directory; "
                    "remove it manually and try again",
                    503,
                )
            shutil.copy2(script, backup)
            marker = {
                "format": 1,
                "from": current,
                "to": target,
                "pid": os.getpid(),
                "pid_start_time": _pid_start_time(os.getpid()),
                "host": HOST,
                "port": PORT,
                "script": script,
                "backup": backup,
                "web_dir": web if serves_web else None,
                "web_backup": web_backup,
                "argv": sys.argv[1:],
                "cwd": os.getcwd(),
                "started_at": datetime.now(timezone.utc).isoformat(),
            }
            _atomic_replace_file(
                marker_path, json.dumps(marker).encode("utf-8")
            )
            if serves_web:
                if os.path.isdir(web_backup):
                    _remove_tree(web_backup)
                os.rename(web, web_backup)
                try:
                    os.rename(staging, web)
                except OSError:
                    os.rename(web_backup, web)
                    raise
                swapped_web = True
            _atomic_replace_file(script, script_data)
            swapped_script = True
            _cleanup_old_backups(script, web if serves_web else None,
                                   backup, web_backup)
            spawn_watchdog(backup, marker_path)
        except BaseException:
            # Anything failing before the restart leaves the old version
            # exactly as it was: restore whatever was already swapped.
            # Each restore step is wrapped: a failing rollback must not
            # mask the original error, and the marker is only removed
            # when the rollback actually completed — kept, it blocks
            # the next update for the pending window and lets startup
            # recovery find the bundle instead of losing it silently.
            rollback_failed = False
            if swapped_script:
                try:
                    _restore_file(backup, script)
                except OSError:
                    rollback_failed = True
            if swapped_web:
                try:
                    _swap_back_web(web, web_backup)
                except OSError:
                    rollback_failed = True
            if staging and os.path.isdir(staging):
                _remove_tree(staging)
            if not rollback_failed:
                _remove_quietly(marker_path)
            raise
        if not defer_restart:
            restart(script)
        restarting = True
        result = {
            "ok": True,
            "from": current,
            "to": target,
            "restarting": True,
            "web_updated": serves_web,
            "auxiliaries": _auxiliary_status(),
        }
        incompatible = [name for name, aux in result["auxiliaries"].items()
                        if aux["present"] and not aux["compatible"]]
        if incompatible:
            # The update itself is fine (sync never depends on the
            # auxiliaries), but say so instead of letting TTS vanish
            # silently after the restart.
            result["warning"] = (
                "auxiliary bundle incompatible with this server: "
                + ", ".join(sorted(incompatible))
                + "; update the TTS bundle manually"
            )
        return result
    finally:
        if restarting:
            # Success: keep the flock fd open until the re-exec. It is
            # O_CLOEXEC, so exec closes it and drops the flock exactly
            # as the new image starts — the new process is not locked
            # out, the watchdog never inherited it (close_fds), and no
            # other process can sneak an update into the gap before
            # the exec. During the watchdog window after the exec, the
            # pending marker (checked under the next update's flock)
            # refuses a second update. If the exec itself fails, the
            # lock staying held is fail-closed and the watchdog still
            # rolls back; _release_held_update_lock is the manual exit.
            _release_held_update_lock()
            _HELD_UPDATE_FILE_LOCK = file_lock
            # Same reasoning for the thread lock: held until exec, the
            # new process starts with a fresh one.
        else:
            _release_update_file_lock(file_lock)
            _UPDATE_LOCK.release()


def _verified_sums(version, fetch):
    data = fetch(_release_asset_url(version, "SHA256SUMS.txt"), _MAX_SUMS_BYTES)
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError as error:
        raise CliError("release checksums are unreadable", 502) from error


def _probe_host(host):
    """The address the watchdog should actually dial for a bind host.

    A wildcard bind (0.0.0.0 / ::) is probed via its loopback; a
    specific SEPIA_HOST (a LAN address, ::1, a hostname) is probed
    as-is, because nothing may be listening on loopback at all — the
    old always-127.0.0.1 probe would roll back a healthy update bound
    to a specific interface. Old markers without a host keep the
    historical loopback probe.
    """
    if host in (None, "", "0.0.0.0"):
        return "127.0.0.1"
    if host == "::":
        return "::1"
    return host


def _watchdog_health(port, host=None):
    probe = _probe_host(host)
    if ":" in probe and not probe.startswith("["):
        # A link-local bind carries a zone id (fe80::1%eth0); in a URL
        # the % must be percent-encoded (%25) or urlopen rejects it
        # and a healthy update bound to that interface rolls back.
        authority = f"[{probe.replace('%', '%25')}]"
    else:
        authority = probe
    try:
        with urllib.request.urlopen(
            f"http://{authority}:{port}/healthz", timeout=3
        ) as response:
            # Capped read: whatever listens on the port during a broken
            # update does not get to stream unbounded bytes at us.
            body = response.read(_MAX_HEALTH_BYTES + 1)
        if len(body) > _MAX_HEALTH_BYTES:
            return None
        payload = json.loads(body.decode("utf-8"))
        return payload if isinstance(payload, dict) else None
    except Exception:
        return None


def _pid_alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    except OSError:
        return False
    return True


def _valid_update_marker(marker, marker_path):
    """The marker drives file restores and a kill; trust nothing in it
    that does not point where a real update would have put it."""
    if not isinstance(marker, dict):
        return False
    script = marker.get("script")
    backup = marker.get("backup")
    if not isinstance(script, str) or not isinstance(backup, str):
        return False
    script = os.path.realpath(script)
    if os.path.realpath(marker_path) != _update_marker_path(script):
        return False
    try:
        # ``from`` may be a beta the update started from; ``to`` is
        # always the stable target it went to.
        _version_tuple(marker.get("from"))
        _stable_version_tuple(marker.get("to"))
    except CliError:
        return False
    if os.path.realpath(backup) != f"{script}.bak-{marker['from']}":
        return False
    port = marker.get("port")
    if not isinstance(port, int) or not 1 <= port <= 65535:
        return False
    host = marker.get("host")
    if host is not None and (
        not isinstance(host, str)
        or len(host) > 255
        or not re.fullmatch(r"[A-Za-z0-9._:%-]+", host)
    ):
        # The host goes into the probe URL; nothing URL-shaped may
        # ride in through a tampered marker.
        return False
    argv = marker.get("argv", [])
    if not isinstance(argv, list) or not all(
        isinstance(arg, str) for arg in argv
    ):
        return False
    web_dir, web_backup = marker.get("web_dir"), marker.get("web_backup")
    if (web_dir is None) != (web_backup is None):
        return False
    if web_dir is not None:
        if not isinstance(web_dir, str) or not isinstance(web_backup, str):
            return False
        expected = f"{os.path.normpath(web_dir)}.bak-{marker['from']}"
        if os.path.normpath(web_backup) != expected:
            return False
    return True


def _pid_is_expected_server(pid, marker):
    """Confirm the PID is the server the marker describes before killing.

    PIDs get reused; a supervisor restart also means the marker PID is
    simply gone. When identity cannot be confirmed, the safe answer is
    not to kill.
    """
    recorded = marker.get("pid_start_time")
    if recorded is not None:
        current = _pid_start_time(pid)
        return current is not None and current == recorded
    # Marker from before start times were recorded: fall back to the
    # command line naming the script (Linux /proc only).
    return _pid_cmdline_names_script(pid, marker["script"])


def _pid_cmdline_names_script(pid, script):
    try:
        with open(f"/proc/{pid}/cmdline", "rb") as handle:
            args = handle.read().split(b"\0")
    except OSError:
        return False
    target = os.path.realpath(script).encode()
    return any(
        os.path.realpath(arg.decode("utf-8", "replace")).encode() == target
        for arg in args
        if arg
    )


def _pid_start_epoch(pid):
    """Wall-clock start time of a process (Linux /proc), or None."""
    ticks = _pid_start_time(pid)
    if ticks is None:
        return None
    try:
        with open("/proc/stat", "rb") as handle:
            for line in handle:
                if line.startswith(b"btime "):
                    boot = int(line.split()[1])
                    break
            else:
                return None
        return boot + ticks / os.sysconf("SC_CLK_TCK")
    except (OSError, ValueError, IndexError):
        return None


def _pid_is_restarted_server(pid, marker):
    """Confirm a *new* PID is this update's broken server, restarted.

    When the broken build crashes, a supervisor (systemd
    Restart=on-failure) brings it back under a fresh PID the marker
    does not name, and that process keeps serving the broken version
    from memory after the files are restored. It may be stopped only
    with identity confirmed — all of: it is the process listening on
    the marker port (checked by the caller), its command line names
    the marker script, and it started at/after the update began (the
    original process, and any unrelated older server, started
    before). Anything less is not killed.
    """
    if not _pid_cmdline_names_script(pid, marker["script"]):
        return False
    started_at = marker.get("started_at")
    if not isinstance(started_at, str):
        return False
    try:
        update_start = datetime.fromisoformat(
            started_at.replace("Z", "+00:00")
        ).timestamp()
    except (TypeError, ValueError):
        return False
    process_start = _pid_start_epoch(pid)
    # Small slack for tick/boot-time rounding; a supervisor restart
    # happens seconds after the marker is written, never before it.
    return process_start is not None and process_start >= update_start - 2


def _listener_pids(port):
    """(pids, occupied): who listens on ``port`` (Linux /proc).

    ``occupied`` is True when a listening socket exists even if its
    owner cannot be identified (another user's process, no /proc) —
    the caller must then neither kill nor spawn into the port.
    """
    inodes = set()
    permission_denied = False
    for table in ("/proc/net/tcp", "/proc/net/tcp6"):
        try:
            with open(table, "r", encoding="ascii") as handle:
                lines = handle.readlines()[1:]
        except PermissionError:
            permission_denied = True
            continue
        except OSError:
            continue
        for line in lines:
            fields = line.split()
            if len(fields) < 10 or fields[3] != "0A":  # LISTEN
                continue
            try:
                if int(fields[1].rsplit(":", 1)[1], 16) == port:
                    inodes.add(fields[9])
            except (ValueError, IndexError):
                continue
    if not inodes:
        if permission_denied:
            # Android 10+ / Termux SELinux blocks /proc/net/tcp*; probe
            # directly so the watchdog does not assume the port is free.
            try:
                with socket.create_connection(
                    (_probe_host(HOST), port), timeout=1
                ):
                    return [], True
            except OSError:
                return [], False
        return [], False
    targets = {f"socket:[{inode}]" for inode in inodes}
    pids = []
    try:
        proc_entries = os.listdir("/proc")
    except OSError:
        return [], True
    for entry in proc_entries:
        if not entry.isdigit():
            continue
        fd_dir = f"/proc/{entry}/fd"
        try:
            fds = os.listdir(fd_dir)
        except OSError:
            continue
        for fd in fds:
            try:
                if os.readlink(os.path.join(fd_dir, fd)) in targets:
                    pids.append(int(entry))
                    break
            except OSError:
                continue
    return sorted(pids), True




def _marker_unchanged(marker_path, original_bytes):
    """True while the marker on disk is still the one being watched.

    A watchdog can outlive its window (hung, suspended machine): the
    marker goes stale, a new update replaces it, and the old watchdog
    must then touch nothing — confirming would delete the new
    update's marker, rolling back would restore the old backup over
    the new update. Byte equality is the identity: any rewrite,
    removal or replacement means another update owns the marker now.
    """
    try:
        with open(marker_path, "rb") as handle:
            return handle.read() == original_bytes
    except OSError:
        return False


def run_update_watchdog(
    marker_path,
    timeout=_WATCHDOG_TIMEOUT,
    poll=_WATCHDOG_POLL,
    fetch_health=None,
    kill=None,
    spawn_server=None,
    find_listener=None,
    sleep=time.sleep,
    now=time.monotonic,
):
    """Confirm the new version, or roll back to the backup. See header.

    Runs as a detached copy of the old script. Only a healthy /healthz
    reporting the target version confirms the update; anything else —
    crash, hang, a supervisor restart-looping the broken build — ends in
    a rollback once the timeout passes. The marker is re-read before
    confirming, reverting or removing anything: if it is no longer the
    marker this watchdog was spawned for, another update owns it and
    this watchdog exits without touching files, processes or marker
    ("superseded").

    Rollback with a supervisor: the broken process may have been
    restarted under a new PID (the marker PID is gone) and keep
    serving the broken version from memory after the files are
    restored. That listener is stopped only when its identity is
    confirmed (see _pid_is_restarted_server) — never on a guess. If
    the port stays occupied by a process that cannot be confirmed,
    the watchdog neither kills it nor spawns a second server into the
    port nor deletes the marker and gives up: it leaves the marker in
    place ("rollback-incomplete"), so /healthz keeps reporting
    update_pending and new updates stay refused for the pending
    window, while the restored files mean the next supervisor/operator
    restart of that process comes up on the old version.

    Every rollback step is wrapped the same way: a failed restore,
    rename, listener lookup or spawn returns "rollback-incomplete"
    with the marker kept, never an exception that kills the watchdog
    and never a "rolled-back" that was not verified — after spawning
    the old version the watchdog probes /healthz for it before the
    marker may be removed.

    Under systemd (``INVOCATION_ID`` in the environment, inherited
    from the unit) the watchdog never spawns its own copy: a
    supervisor with RestartSec longer than the probe window would
    otherwise bring up a second server next to the watchdog's. The
    marker stays and the supervisor's restart loads the restored
    files. The cost, accepted: a unit with Restart=no stays down
    until the operator restarts it, with update_pending saying why.
    """
    fetch_health = fetch_health or _watchdog_health
    kill = kill or os.kill
    find_listener = find_listener or _listener_pids
    try:
        with open(marker_path, "rb") as handle:
            marker_bytes = handle.read()
        marker = json.loads(marker_bytes.decode("utf-8"))
    except (OSError, ValueError):
        return "no-marker"
    if not _valid_update_marker(marker, marker_path):
        return "invalid-marker"
    host = marker.get("host")

    def unchanged():
        return _marker_unchanged(marker_path, marker_bytes)

    def safe_health():
        try:
            health = fetch_health(marker["port"], host)
        except Exception:
            return None
        return health if isinstance(health, dict) else None

    deadline = now() + timeout
    # Three consecutive healthy answers, not one: a single healthz
    # can come from a new build that is about to crash again, and
    # confirming on it would remove the marker (and the rollback)
    # for an update that is not actually serving.
    consecutive = 0
    while now() < deadline:
        if not unchanged():
            return "superseded"
        health = safe_health()
        if health and health.get("ok") and health.get("version") == marker["to"]:
            if not unchanged():
                return "superseded"
            consecutive += 1
            if consecutive >= 3:
                _remove_quietly(marker_path)
                return "confirmed"
        else:
            consecutive = 0
        sleep(poll)

    if not unchanged():
        return "superseded"
    # Roll back: restore files first, then stop the broken process, then
    # make sure something is serving the old version again. A restore
    # that fails is not papered over: the marker stays, nothing is
    # killed or spawned on top of half-restored files, and the outcome
    # says the rollback did not finish.
    restore_failed = False
    try:
        _restore_file(marker["backup"], marker["script"])
    except OSError:
        restore_failed = True
    web_dir, web_backup = marker.get("web_dir"), marker.get("web_backup")
    if web_dir and web_backup:
        if os.path.isdir(web_backup) and not os.path.islink(web_backup):
            try:
                _swap_back_web(web_dir, web_backup)
            except OSError:
                restore_failed = True
        elif os.path.isfile(os.path.join(web_dir, "index.html")):
            # Backup gone but a bundle in place: startup recovery
            # already renamed the backup home (see
            # _recover_missing_web), so the web side is restored.
            pass
        else:
            restore_failed = True
    if restore_failed:
        return "rollback-incomplete"

    def stop(pid, confirm):
        for sig in (signal.SIGTERM, signal.SIGKILL):
            # Re-confirm before each signal: the process may have died
            # and its PID been reused since the last check.
            try:
                if not confirm(pid):
                    return
            except Exception:
                return
            try:
                kill(pid, sig)
            except OSError:
                return
            for _ in range(50):
                if not _pid_alive(pid):
                    return
                sleep(0.1)
            if not _pid_alive(pid):
                return

    pid = marker.get("pid")
    try:
        expected_alive = (
            isinstance(pid, int)
            and pid != os.getpid()
            and _pid_alive(pid)
            and _pid_is_expected_server(pid, marker)
        )
    except Exception:
        expected_alive = False
    if expected_alive:
        stop(pid, lambda p: _pid_is_expected_server(p, marker))

    def probe_restored():
        # A supervisor (systemd Restart=on-failure) may already have
        # brought the restored old version up; only spawn our own copy
        # if the port stays dead, so two servers never fight over it.
        consecutive = 0
        for _ in range(20):
            health = safe_health()
            if health and health.get("ok") and health.get("version") == marker["from"]:
                consecutive += 1
                if consecutive >= 2:
                    return True
            else:
                consecutive = 0
            sleep(0.5)
        return False

    def finish_rolled_back():
        if not unchanged():
            return "superseded"
        if not _remove_quietly(marker_path):
            return "rollback-incomplete"
        return "rolled-back"

    def lookup_listener():
        try:
            pids, occupied = find_listener(marker["port"])
        except Exception:
            return None, True
        return [p for p in pids if p != os.getpid()], occupied

    if probe_restored():
        return finish_rolled_back()
    if not unchanged():
        return "superseded"
    # The old version is not answering. Either the port is dead (spawn
    # our own copy) or something still holds it — typically the broken
    # build restarted by a supervisor under a new PID.
    listener_pids, occupied = lookup_listener()
    if occupied:
        try:
            confirmed = bool(listener_pids) and all(
                _pid_is_restarted_server(p, marker) for p in listener_pids
            )
        except Exception:
            confirmed = False
        if confirmed:
            for listener in listener_pids:
                stop(listener, lambda p: _pid_is_restarted_server(p, marker))
            if probe_restored():
                return finish_rolled_back()
            if not unchanged():
                return "superseded"
            listener_pids, occupied = lookup_listener()
            if occupied:
                # Still held (kill failed or it respawned broken):
                # leave the marker for the next restart to resolve.
                return "rollback-incomplete"
        else:
            # Occupied by a process we cannot confirm is ours. Never
            # kill on a guess, never spawn into the port, never delete
            # the marker and pretend the rollback finished.
            return "rollback-incomplete"
    if not unchanged():
        return "superseded"
    if "INVOCATION_ID" in os.environ:
        # systemd owns restarting this service (see docstring): with
        # RestartSec beyond the probe window, spawning here would put
        # a second server next to the supervisor's. Files are already
        # restored, so its restart comes up on the old version; the
        # marker stays until it goes stale.
        return "rollback-incomplete"
    try:
        if spawn_server is not None:
            spawn_server(marker)
        else:
            subprocess.Popen(
                [sys.executable, "-u", marker["script"],
                 *marker.get("argv", [])],
                cwd=marker.get("cwd") or None,
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
                close_fds=True,
            )
    except Exception:
        return "rollback-incomplete"
    # Spawned is not serving: only a /healthz answering as the old
    # version earns removing the marker and calling this rolled back.
    if probe_restored():
        return finish_rolled_back()
    return "rollback-incomplete"

def _remove_quietly(path):
    """Unlink if present; True when the path is gone afterwards."""
    try:
        os.unlink(path)
    except FileNotFoundError:
        return True
    except OSError:
        return False
    return True


class Server(ThreadingHTTPServer):
    # ThreadingHTTPServer already inherits allow_reuse_address=True (SO_REUSEADDR,
    # from HTTPServer) and sets daemon_threads=True itself so idle keep-alive
    # connections never block shutdown; in-flight writes are drained via
    # DATA_LOCK in main() and _schedule_restart().
    allow_reuse_port = False


class ServerV6(Server):
    # SEPIA_HOST=::1 (or ::) needs an IPv6 socket; the default AF_INET
    # server cannot bind those at all.
    address_family = socket.AF_INET6


def _server_class(host):
    return ServerV6 if ":" in host else Server



def _is_loopback(address):
    ip = ipaddress.ip_address(address)
    # A dual-stack :: bind reports IPv4 loopback as ::ffff:127.0.0.1.
    mapped = getattr(ip, "ipv4_mapped", None)
    return (mapped or ip).is_loopback


class Handler(BaseHTTPRequestHandler):
    server_version = "SepiaServer/" + VERSION

    def _authorized(self, admin=False):
        supplied = self.headers.get("Authorization", "")
        valid_token = bool(TOKEN) and hmac.compare_digest(supplied.encode("utf-8"), ("Bearer " + TOKEN).encode("utf-8"))
        loopback = _is_loopback(self.client_address[0])
        if TOKEN and not valid_token:
            self._send_json(401, {"error": "authentication required"})
            return False
        if admin and not loopback and not valid_token:
            self._send_json(403, {"error": "configure through SSH/localhost, or authenticate with SEPIA_TOKEN"})
            return False
        return True

    def _drain_chunked(self):
        """Discard a chunked body, bounded in size and time.

        Answering 411 and closing while the client is still sending
        turns the close into a reset: the client dies with BrokenPipe
        before it can read the refusal. Draining first (without ever
        acting on the bytes) lets the refusal actually arrive. A body
        that is malformed, oversized or too slow is abandoned and the
        connection closes anyway.
        """
        deadline = time.monotonic() + 10
        total = 0
        try:
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return
                self.connection.settimeout(remaining)
                line = self.rfile.readline(8192)
                if not line.endswith(b"\n"):
                    return
                size_text = line.split(b";", 1)[0].strip()
                if not re.fullmatch(rb"[0-9a-fA-F]+", size_text):
                    return
                size = int(size_text, 16)
                if size == 0:
                    # Trailers end at the first blank line.
                    for _ in range(100):
                        remaining = deadline - time.monotonic()
                        if remaining <= 0:
                            return
                        self.connection.settimeout(remaining)
                        trailer = self.rfile.readline(8192)
                        if trailer in (b"\r\n", b"\n", b""):
                            return
                    return
                total += size
                if total > MAX_BODY_BYTES:
                    return
                left = size + 2  # chunk data plus its trailing CRLF
                tail = b""
                while left:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        return
                    self.connection.settimeout(remaining)
                    chunk = self.rfile.read(min(65536, left))
                    if not chunk:
                        return
                    tail = (tail + chunk)[-2:]
                    left -= len(chunk)
                if tail != b"\r\n":
                    return
        except (OSError, ValueError):
            return
        finally:
            try:
                self.connection.settimeout(30)
            except OSError:
                pass

    def _reject_chunked(self):
        """Refuse Transfer-Encoding bodies outright, or return False.

        BaseHTTPRequestHandler does not decode Transfer-Encoding bodies, so
        a chunked or encoded body read as Content-Length 0 was silently an
        empty body: a chunked update request meant "latest" and a chunked
        PUT replace wiped the collection with the default.
        """
        encoding = self.headers.get("Transfer-Encoding", "").strip().lower()
        if not encoding:
            return False
        if "chunked" in encoding:
            self._drain_chunked()
            self.close_connection = True
            self._send_json(411, {"error": "chunked request bodies are not accepted; send Content-Length"})
            return True
        self.close_connection = True
        self._send_json(501, {"error": "Transfer-Encoding is not supported; send Content-Length"})
        return True

    def _content_length(self, *, max_bytes=MAX_BODY_BYTES, required=False):
        raw_header = self.headers.get("Content-Length")
        if raw_header is None:
            if required:
                raise CliError("Content-Length header is required", 411)
            return 0
        try:
            length = int(raw_header)
        except ValueError:
            raise CliError("invalid content length", 400)
        if length < 0:
            raise CliError("invalid content length", 400)
        if length > max_bytes:
            raise CliError("payload too large", 413)
        return length

    def _json_body(self, *, max_bytes=MAX_BODY_BYTES):
        encoding = self.headers.get("Transfer-Encoding", "").strip().lower()
        if encoding:
            raise CliError(
                "Transfer-Encoding request bodies are not accepted; send Content-Length",
                411 if "chunked" in encoding else 501,
            )
        length = self._content_length(max_bytes=max_bytes)
        try:
            return json.loads(self.rfile.read(length).decode("utf-8"))
        except (json.JSONDecodeError, UnicodeDecodeError):
            raise CliError("invalid json")

    def do_POST(self):
        if self._reject_chunked():
            return
        route = urllib.parse.urlsplit(self.path).path
        if route == "/api/server-update":
            self._server_update()
            return
        if route == "/api/tts/speech":
            self._tts_speech()
            return
        if route != "/api/cli":
            self.send_error(404)
            return
        if not self._authorized():
            return
        if self.headers.get("Content-Type", "").split(";", 1)[0].strip() != "application/json":
            self._send_json(415, {"error": "application/json required"})
            return
        try:
            payload = self._json_body()
            with DATA_LOCK:
                if not server_config()["cliEnabled"]:
                    raise CliError("CLI disabled; enable it in server settings or run: python3 main.py --cli on", 403)
                result = cli_operation(payload)
            self._send_json(200, result)
        except CliError as error:
            self._send_json(error.status, {"error": str(error)})


    def setup(self):
        super().setup()
        self.connection.settimeout(30)

    def log_message(self, format, *args):  # noqa: A002
        pass

    def _send_json(self, status, payload, *, extra_headers=None):
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        accepts_gzip = "gzip" in self.headers.get("Accept-Encoding", "").lower()
        encoded = (
            gzip.compress(body, compresslevel=5)
            if accepts_gzip and len(body) > 1024
            else body
        )
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Vary", "Accept-Encoding")
        if extra_headers:
            for key, value in extra_headers.items():
                self.send_header(key, value)
        if encoded is not body:
            self.send_header("Content-Encoding", "gzip")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        try:
            self.wfile.write(encoded)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _static_path(self, url_path):
        path = urllib.parse.urlsplit(url_path).path
        path = posixpath.normpath(urllib.parse.unquote(path))
        if path in ("", "/", "."):
            path = "/index.html"
        path = path.lstrip("/")
        full = os.path.realpath(os.path.join(WEB_DIR, path))
        web_root = os.path.realpath(WEB_DIR)
        if not full.startswith(web_root + os.sep) and full != web_root:
            return None
        return full

    def _cache_control_for(self, full):
        rel = os.path.relpath(full, os.path.normpath(WEB_DIR)).replace(os.sep, "/")
        if rel in NO_CACHE_FILES:
            return "no-cache, must-revalidate"
        if HASHED_NAME.search(rel):
            return "public, max-age=31536000, immutable"
        return "no-cache, must-revalidate"

    def _resolve_static(self):
        full = self._static_path(self.path)
        if full is None or not os.path.isfile(full):
            return None, None, None, None
        content_type, _ = mimetypes.guess_type(full)
        content_type = content_type or "application/octet-stream"
        try:
            mtime = os.path.getmtime(full)
        except OSError:
            return None, None, None, None
        return full, content_type, mtime, self._cache_control_for(full)

    def _serve_static(self, head_only=False):
        full, content_type, mtime, cache_control = self._resolve_static()
        if full is None:
            self.send_error(404, "Not Found")
            return

        if _not_modified(self.headers.get("If-Modified-Since"), mtime):
            self.send_response(304)
            self.send_header("Cache-Control", cache_control)
            self.send_header("Last-Modified", self.date_time_string(int(mtime)))
            self.end_headers()
            return

        try:
            size = os.path.getsize(full)
            handle = None if head_only else open(full, "rb")
        except OSError:
            self.send_error(404, "Not Found")
            return
        try:
            self.send_response(200)
            self.send_header("Content-Type", content_type)
            self.send_header("Cache-Control", cache_control)
            self.send_header("Last-Modified", self.date_time_string(int(mtime)))
            self.send_header("Content-Length", str(size))
            self.end_headers()
            if handle is not None:
                try:
                    shutil.copyfileobj(handle, self.wfile, 65536)
                except (BrokenPipeError, ConnectionResetError):
                    pass
        finally:
            if handle is not None:
                handle.close()

    def _tts_speech(self):
        if not self._authorized():
            return
        if not TOKEN and not _is_loopback(self.client_address[0]):
            self._send_json(403, {"error": "set SEPIA_TOKEN before exposing speech to the network"})
            return
        if self.headers.get("Content-Type", "").split(";", 1)[0].strip() != "application/json":
            self._send_json(415, {"error": "application/json required"})
            return
        try:
            payload = self._json_body(max_bytes=16 * 1024)
        except CliError as error:
            self._send_json(error.status, {"error": str(error)})
            return
        backend = tts_backend()
        if backend is None or not tts_capabilities()["enabled"]:
            self._send_json(503, {"error": "server TTS unavailable"})
            return
        try:
            model, directory = tts_source()
            data = backend.synthesize(directory, payload, **({"model": model} if model else {}))
        except backend.TtsError as error:
            headers = {"Retry-After": "1"} if error.status == 429 else None
            self._send_json(error.status, {"error": str(error)}, extra_headers=headers)
            return
        except Exception:
            self._send_json(503, {"error": "speech synthesis failed"})
            return
        self.send_response(200)
        self.send_header("Content-Type", "audio/wav")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _manage_tts(self, write=False):
        if not self._authorized(admin=True):
            return
        manager = tts_manager()
        backend = tts_backend()
        if manager is None or backend is None:
            self._send_json(503, {"error": "optional TTS server bundle unavailable"})
            return
        try:
            if write:
                body = self._json_body(max_bytes=4096)
                if not isinstance(body, dict) or not isinstance(body.get("action"), str):
                    raise CliError("invalid model action")
                action = body["action"]
                # Serialize TTS management operations against each other
                # without holding DATA_LOCK across slow model unloads or
                # directory deletions (which would stall library sync).
                with _TTS_MANAGE_LOCK:
                    with DATA_LOCK:
                        enabled = server_config()["ttsEnabled"]
                    if action != "disable":
                        manager.change(action, body.get("model"), enabled)
                    if action in ("activate", "disable"):
                        with DATA_LOCK:
                            config = server_config()
                            config["ttsEnabled"] = action == "activate"
                            _write_json_atomic("server-config.json", config)
                        if action == "disable" and hasattr(backend, "unload"):
                            backend.unload()
            self._send_json(200, manager.status(server_config()["ttsEnabled"]))
        except (CliError, backend.TtsError) as error:
            self._send_json(error.status, {"error": str(error)})
        except (ValueError, OSError):
            self._send_json(503, {"error": "model management unavailable"})

    def _authorized_update(self):
        # Replacing the running code is the most privileged operation
        # this server has, and loopback proves nothing behind a local
        # reverse proxy (every remote caller arrives as 127.0.0.1), so a
        # valid SEPIA_TOKEN is required always — even from localhost.
        # With no token configured, remote update is simply off.
        if not TOKEN:
            self._send_json(403, {"error": "remote update requires SEPIA_TOKEN to be configured on the server"})
            return False
        supplied = self.headers.get("Authorization", "")
        if not hmac.compare_digest(
            supplied.encode("utf-8"), ("Bearer " + TOKEN).encode("utf-8")
        ):
            self._send_json(401, {"error": "authentication required"})
            return False
        return True

    def _server_update(self):
        # JSON only, and the body may name a version but never a URL or
        # code (see perform_server_update).
        if not self._authorized_update():
            return
        if self.headers.get("Content-Type", "").split(";", 1)[0].strip() != "application/json":
            self._send_json(415, {"error": "application/json required"})
            return
        try:
            length = self._content_length(max_bytes=4096)
            body = self._json_body(max_bytes=4096) if length else {}
            if not isinstance(body, dict) or any(k != "version" for k in body):
                raise CliError("only an optional version may be sent")
            result = perform_server_update(
                body.get("version"), defer_restart=True
            )
            # The restart is scheduled only after the 202 is written:
            # exec'ing first could cut the response at the proxy and
            # the app would report failure for a restarting update.
            # It is scheduled even if writing fails — the swap and the
            # watchdog already happened, and not restarting would let
            # the watchdog roll back a good update.
            try:
                self._send_json(202, result)
                self.wfile.flush()
            except OSError:
                pass
            finally:
                _schedule_restart(_script_path())
        except CliError as error:
            self._send_json(error.status, {"error": str(error)})
        except (ValueError, OSError) as error:
            self._send_json(503, {"error": f"update unavailable: {error}"})

    def do_GET(self):
        route = urllib.parse.urlsplit(self.path).path
        if route == "/api/server-update":
            if not self._authorized(admin=True):
                return
            self._send_json(200, {
                "version": VERSION,
                "self_update": True,
                "self_update_enabled": bool(TOKEN),
                "update_pending": os.path.exists(
                    _update_marker_path(_script_path())
                ),
            })
            return
        if route == "/api/tts/manage":
            self._manage_tts()
            return
        if route == "/healthz":
            self._send_json(200, health_payload())
            return
        if route.startswith("/api/") and not self._authorized():
            return
        if route == "/api/tts/voices":
            self._send_json(200, tts_capabilities())
            return
        if route == "/api/server-config":
            with DATA_LOCK:
                config = server_config()
            self._send_json(200, config)
            return
        if route in API_FILES:
            filename, default = API_FILES[route]
            try:
                with DATA_LOCK:
                    payload = canonical_payload(_read_json(filename, default, strict=True))
            except CliError as error:
                self._send_json(error.status, {"error": str(error)})
                return
            self._send_json(200, payload)
            return
        self._serve_static()

    def do_HEAD(self):
        route = urllib.parse.urlsplit(self.path).path
        if route.startswith("/api/") and not self._authorized():
            return
        if route == "/healthz" or route in API_FILES:
            self.send_response(200)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            return
        self._serve_static(head_only=True)

    def do_PUT(self):
        if self._reject_chunked():
            return
        route = urllib.parse.urlsplit(self.path).path
        if route == "/api/tts/manage":
            self._manage_tts(write=True)
            return
        if not self._authorized(admin=route == "/api/server-config"):
            return
        if route == "/api/server-config":
            try:
                payload = self._json_body()
                if not isinstance(payload, dict) or not payload or any(k not in {"cliEnabled", "ttsEnabled"} or type(v) is not bool for k, v in payload.items()):
                    raise CliError("server flags must be booleans")
                with DATA_LOCK:
                    if payload.get("ttsEnabled") is True and not tts_capabilities().get("available"):
                        raise CliError("install the optional TTS runtime and model first", 503)
                    config = server_config()
                    config.update(payload)
                    _write_json_atomic("server-config.json", config)
                self._send_json(200, server_config())
            except CliError as error:
                self._send_json(error.status, {"error": str(error)})
            return
        if route not in API_FILES:
            self.send_error(404, "Not Found")
            return
        filename, default = API_FILES[route]
        try:
            length = self._content_length(max_bytes=MAX_BODY_BYTES, required=True)
        except CliError as error:
            self._send_json(error.status, {"error": str(error)})
            return
        if length == 0:
            self._send_json(400, {"error": "empty request body"})
            return
        raw = self.rfile.read(length)
        try:
            value = json.loads(raw.decode("utf-8"))
        except (json.JSONDecodeError, UnicodeDecodeError):
            self._send_json(400, {"error": "invalid json"})
            return
        if not isinstance(value, type(default)):
            self._send_json(400, {"error": "unexpected payload type"})
            return

        try:
            with DATA_LOCK:
                value = canonical_payload(value)
                merge_requested = self.headers.get(MERGE_HEADER, "").lower() == "merge"
                if merge_requested and isinstance(default, list):
                    existing = canonical_payload(_read_json(filename, default, strict=True))
                    purge_before = datetime.now(timezone.utc) - timedelta(days=35)
                    value = merge_records(existing, value, purge_before=purge_before)
                elif merge_requested and isinstance(default, dict):
                    existing = canonical_payload(_read_json(filename, default, strict=True))
                    value = merge_settings(existing, value)
                _write_json_atomic(filename, value)
        except CliError as error:
            self._send_json(error.status, {"error": str(error)})
            return
        except ValueError as error:
            self._send_json(400, {"error": str(error)})
            return
        self._send_json(200, value)

    def do_OPTIONS(self):
        self.send_response(204)
        self.end_headers()


def main():
    if len(sys.argv) >= 3 and sys.argv[1] == "--update-watchdog":
        # Detached copy of the previous version confirming a self-update
        # or rolling it back; never serves requests itself.
        run_update_watchdog(sys.argv[2])
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", choices=("on", "off"), help="enable/disable terminal access and exit")
    args = parser.parse_args()
    if args.cli:
        configure_cli(args.cli == "on")
        print(json.dumps(server_config()))
        return
    legacy_timezone()  # Fail before serving if an explicitly configured IANA zone is invalid.
    # Restore a web/ lost to a death mid-update-swap before makedirs
    # creates an empty one that would mask the loss (see
    # _recover_missing_web). Best-effort: never blocks serving.
    if _recover_missing_web():
        print("Sepia server restored web bundle lost during an update")
    global _ACTIVE_SERVER, _PENDING_RESTART
    _PENDING_RESTART = None
    os.makedirs(DATA_DIR, exist_ok=True)
    os.makedirs(WEB_DIR, exist_ok=True)
    if not TOKEN:
        try:
            is_local = _is_loopback(HOST)
        except ValueError:
            is_local = False
        if not is_local:
            print(
                f"WARNING: Sepia server binding to {HOST}:{PORT} without "
                "SEPIA_TOKEN. Set SEPIA_TOKEN to protect your library on the network.",
                file=sys.stderr,
                flush=True,
            )
    server = _server_class(HOST)((HOST, PORT), Handler)
    server.timeout = 30
    _ACTIVE_SERVER = server
    print(f"Sepia server listening on :{PORT} (web={WEB_DIR}, data={DATA_DIR})")

    # Shut the listening socket down cleanly on the signal `pkill` sends, so a
    # restart is not racing a process that is still holding the port.
    def _stop(signum, _frame):
        print(f"Sepia server stopping on signal {signum}")
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)

    try:
        server.serve_forever()
    finally:
        _ACTIVE_SERVER = None
        server.server_close()
        # Wait for any in-flight JSON write to finish its atomic replace.
        with DATA_LOCK:
            pass
    if _PENDING_RESTART is not None:
        script = _PENDING_RESTART
        _PENDING_RESTART = None
        _exec_restart(script)


if __name__ == "__main__":
    main()
