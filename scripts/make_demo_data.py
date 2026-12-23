#!/usr/bin/env python3
"""Make a synthetic chat.db + attachments so Messages Diet can be tried safely.

Nothing here touches your real ~/Library/Messages.

    python3 scripts/make_demo_data.py --out .build/demo --large
"""
import argparse
import os
import sqlite3
import time
from pathlib import Path

APPLE_EPOCH = 978_307_200


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", default=".build/demo")
    parser.add_argument("--large", action="store_true", help="sparse files with bigger sizes for screenshots")
    args = parser.parse_args()

    out = Path(args.out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    for name in ("chat.db", "chat.db-wal", "chat.db-shm"):
        try:
            (out / name).unlink()
        except FileNotFoundError:
            pass

    attachments_dir = out / "Attachments"
    attachments_dir.mkdir(exist_ok=True)

    db = sqlite3.connect(out / "chat.db")
    db.execute("PRAGMA journal_mode=WAL")
    db.executescript(
        """
        CREATE TABLE chat (
            ROWID INTEGER PRIMARY KEY AUTOINCREMENT,
            guid TEXT,
            chat_identifier TEXT,
            service_name TEXT,
            display_name TEXT
        );
        CREATE TABLE handle (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT, service TEXT);
        CREATE TABLE message (
            ROWID INTEGER PRIMARY KEY AUTOINCREMENT,
            guid TEXT,
            text TEXT,
            handle_id INTEGER DEFAULT 0,
            date INTEGER,
            is_from_me INTEGER DEFAULT 0
        );
        CREATE TABLE attachment (
            ROWID INTEGER PRIMARY KEY AUTOINCREMENT,
            guid TEXT,
            created_date INTEGER DEFAULT 0,
            filename TEXT,
            uti TEXT,
            mime_type TEXT,
            transfer_state INTEGER DEFAULT 0,
            total_bytes INTEGER DEFAULT 0,
            is_outgoing INTEGER DEFAULT 0
        );
        CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER, PRIMARY KEY (chat_id, message_id));
        CREATE TABLE message_attachment_join (message_id INTEGER, attachment_id INTEGER, PRIMARY KEY (message_id, attachment_id));
        CREATE TABLE chat_handle_join (chat_id INTEGER, handle_id INTEGER);
        """
    )

    db.executemany(
        "INSERT INTO chat (ROWID, guid, chat_identifier, service_name, display_name) VALUES (?, ?, ?, ?, ?)",
        [
            (1, "chat-1", "+15550142", "iMessage", ""),
            (2, "chat-2", "group-weekend", "iMessage", "Weekend Crew"),
            (3, "chat-3", "+15550199", "iMessage", ""),
            (4, "chat-4", "+15550188", "SMS", ""),
        ],
    )
    db.executemany(
        "INSERT INTO handle (ROWID, id, service) VALUES (?, ?, ?)",
        [(1, "+15550142", "iMessage"), (2, "group-weekend", "iMessage"), (3, "+15550188", "SMS")],
    )

    now_ns = int((time.time() - APPLE_EPOCH) * 1_000_000_000)
    for index in range(1, 8):
        db.execute(
            "INSERT INTO message (ROWID, guid, text, date) VALUES (?, ?, ?, ?)",
            (index, f"message-{index}", f"text {index}", now_ns - index * 1_000_000_000),
        )
    for chat_id, message_id in [(1, 1), (1, 2), (1, 3), (2, 4), (2, 5), (2, 6), (4, 7), (3, 8)]:
        db.execute("INSERT INTO chat_message_join (chat_id, message_id) VALUES (?, ?)", (chat_id, message_id))
    db.execute("INSERT INTO message (ROWID, guid, text, date) VALUES (8, 'message-8', 'text 8', ?)", (now_ns,))

    video_marker = b"MDEMO-VIDEO-0001\n"
    photo_marker = b"MDEMO-PHOTO-0001\n"
    unique_marker = b"MDEMO-UNIQUE-0001\n"

    if args.large:
        video_size = 380 * 1024 * 1024
        photo_size = 42 * 1024 * 1024
        unique_size = 5 * 1024 * 1024
    else:
        video_size = 4 * 1024 * 1024
        photo_size = 1 * 1024 * 1024 + 321
        unique_size = 120_000

    def make_file(name, marker, size):
        path = attachments_dir / name
        with open(path, "wb") as handle:
            handle.write(marker)
            handle.truncate(size)
        return path

    files = {
        "video1": make_file("VID_2041.mov", video_marker, video_size),
        "video2": make_file("VID_2041 copy.mov", video_marker, video_size),
        "video3": make_file("Weekend clip.mov", video_marker, video_size),
        "photo1": make_file("IMG_4412.HEIC", photo_marker, photo_size),
        "photo2": make_file("IMG_4412 (1).HEIC", photo_marker, photo_size),
        "unique": make_file("lease.pdf", unique_marker, unique_size),
    }

    uti = {
        "video1": "com.apple.quicktime-movie",
        "video2": "com.apple.quicktime-movie",
        "video3": "com.apple.quicktime-movie",
        "photo1": "public.heic",
        "photo2": "public.heic",
        "unique": "com.adobe.pdf",
    }

    # attachment 1..6 have files; 7 is a record whose file is no longer on disk.
    rows = []
    for index, key in enumerate(["video1", "video2", "video3", "photo1", "photo2", "unique"], start=1):
        rows.append(
            (index, f"att-{index}", now_ns - index * 1_000_000, str(files[key]), uti[key], "application/octet-stream", files[key].stat().st_size)
        )
    rows.append((7, "att-7", now_ns, str(attachments_dir / "missing_photo.png"), "public.png", "image/png", 12_345))
    db.executemany(
        """INSERT INTO attachment (ROWID, guid, created_date, filename, uti, mime_type, total_bytes)
           VALUES (?, ?, ?, ?, ?, ?, ?)""",
        rows,
    )
    db.executemany(
        "INSERT INTO message_attachment_join (message_id, attachment_id) VALUES (?, ?)",
        [(1, 1), (4, 2), (6, 3), (2, 4), (5, 5), (1, 6), (7, 7)],
    )
    db.commit()
    db.close()

    total = sum(p.stat().st_size for p in files.values()) + 12_345
    print(f"demo database: {out / 'chat.db'}")
    print(f"demo attachments: {attachments_dir}")
    print(f"total attachment bytes: {total:,} ({total / 1e9:.2f} GB)")
    print()
    print("Run Messages Diet against it (does not touch real Messages):")
    print(f'  MESSAGES_DIET_DB_PATH="{out / "chat.db"}" MESSAGES_DIET_SUPPORT_DIR="{out / "support"}" \\')
    print('    "dist/Messages Diet.app/Contents/MacOS/MessagesDiet"')


if __name__ == "__main__":
    main()
