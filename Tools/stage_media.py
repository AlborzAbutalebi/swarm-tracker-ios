#!/usr/bin/env python3
"""Stage ONE reviewed media file in a followed folder. No network or folder scanning."""
import argparse
import hashlib
import json
import os
import re
import stat
import uuid
from pathlib import Path

LIMIT = 50_000_000
EXTENSIONS = {"png": "image", "jpg": "image", "mp4": "video", "pdf": "pdf"}
_DIR_FLAGS = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
_FILE_FLAGS = os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW


def read_checked(fd):
    with os.fdopen(fd, "rb") as f:
        st = os.fstat(f.fileno())
        if not stat.S_ISREG(st.st_mode) or st.st_nlink != 1:
            raise ValueError("Select a single regular file, not a link or directory")
        if not 0 < st.st_size <= LIMIT:
            raise ValueError("Attachment must be between 1 byte and 50 MB")
        data = f.read(LIMIT + 1)
        if not 0 < len(data) <= LIMIT:
            raise ValueError("Attachment size changed or is outside the limit")
        return data


def signature(data, ext):
    return ((ext == "png" and data.startswith(b"\x89PNG\r\n\x1a\n"))
            or (ext == "jpg" and data.startswith(b"\xff\xd8\xff"))
            or (ext == "pdf" and data.startswith(b"%PDF-"))
            or (ext == "mp4" and len(data) >= 16 and data[4:8] == b"ftyp"
                and data[8:12] in {b"isom", b"iso2", b"mp41", b"mp42", b"avc1", b"M4V ", b"MSNV", b"dash"}))


def reference(filename, kind):
    match = re.fullmatch(r"([0-9a-f]{64})\.(png|jpg|mp4|pdf)", filename)
    if not match or EXTENSIONS[match[2]] != kind:
        raise ValueError("Invalid private media reference")
    return match[1], match[2]


def check_at(directory, filename, kind):
    checksum, ext = reference(filename, kind)
    data = read_checked(os.open(filename, _FILE_FLAGS, dir_fd=directory))
    if hashlib.sha256(data).hexdigest() != checksum or not signature(data, ext):
        raise ValueError("Staged file does not match the media reference")
    return len(data)


def stage(folder, source):
    ext = source.suffix.lower().removeprefix(".")
    if ext == "jpeg":
        ext = "jpg"
    if ext not in EXTENSIONS:
        raise ValueError("Use a PNG, JPEG, MP4 or PDF file")
    data = read_checked(os.open(source, _FILE_FLAGS))
    if not signature(data, ext):
        raise ValueError("File type does not match its extension")
    kind = EXTENSIONS[ext]
    filename = hashlib.sha256(data).hexdigest() + "." + ext
    root = os.open(folder, _DIR_FLAGS)
    try:
        if os.fstat(root).st_uid != os.getuid():
            raise ValueError("The followed folder must belong to this user")
        try:
            os.mkdir("media", 0o700, dir_fd=root)
        except FileExistsError:
            pass
        directory = os.open("media", _DIR_FLAGS, dir_fd=root)
        try:
            if os.fstat(directory).st_uid != os.getuid():
                raise ValueError("The media directory must belong to this user")
            try:
                check_at(directory, filename, kind)
            except FileNotFoundError:
                tmp = ".new-" + uuid.uuid4().hex
                fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=directory)
                try:
                    with os.fdopen(fd, "wb") as f:
                        f.write(data); f.flush(); os.fsync(f.fileno())
                    try:
                        os.link(tmp, filename, src_dir_fd=directory, dst_dir_fd=directory, follow_symlinks=False)
                    except FileExistsError:
                        pass
                finally:
                    os.unlink(tmp, dir_fd=directory)
            check_at(directory, filename, kind)
            return {"kind": kind, "relativePath": "media/" + filename}
        finally:
            os.close(directory)
    finally:
        os.close(root)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--reviewed", required=True, action="store_true", help="I reviewed this exact file for this folder's audience")
    parser.add_argument("--folder", required=True, type=Path)
    parser.add_argument("file", type=Path)
    args = parser.parse_args()
    print(json.dumps(stage(args.folder, args.file)))


if __name__ == "__main__":
    main()
