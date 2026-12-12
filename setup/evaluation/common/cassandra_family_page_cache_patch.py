#!/usr/bin/env python3
"""Inject Cassandra-family SSTable page-cache eviction for evaluation runs."""

from __future__ import annotations

import argparse
import pathlib


def replace_once(text: str, old: str, new: str, marker: str, file_label: str) -> str:
    if marker in text:
        return text
    if old not in text:
        raise SystemExit(f"missing patch anchor {marker!r} in {file_label}")
    return text.replace(old, new, 1)


def patch_channel_proxy(path: pathlib.Path) -> None:
    text = path.read_text(encoding="utf-8")
    text = replace_once(
        text,
        """    private final String filePath;\n    private final FileChannel channel;\n\n    public static FileChannel openChannel(File file)\n""",
        """    private static final long NOFDB_PAGE_SIZE_BYTES = 4096L;\n    private static final boolean NOFDB_DROP_PAGE_CACHE_AFTER_SSTABLE_READ = nofdbDropPageCacheAfterSstableRead();\n\n    private final String filePath;\n    private final FileChannel channel;\n    private final int fileDescriptor;\n\n    private static boolean nofdbDropPageCacheAfterSstableRead()\n    {\n        String property = System.getProperty(\"nofdb.eval.sstable_read_drop_page_cache\", \"\");\n        if (property != null && property.length() > 0)\n            return nofdbBool(property);\n        return nofdbBool(System.getenv(\"NOFDB_CASSANDRA_FAMILY_SSTABLE_READ_DROP_PAGE_CACHE\"));\n    }\n\n    private static boolean nofdbBool(String value)\n    {\n        if (value == null)\n            return false;\n        String lower = value.toLowerCase();\n        return lower.equals(\"1\") || lower.equals(\"true\") || lower.equals(\"yes\") || lower.equals(\"on\");\n    }\n\n    private static boolean nofdbIsSSTableComponent(String path)\n    {\n        return path != null &&\n               (path.endsWith(\"-Data.db\") ||\n                path.endsWith(\"-Index.db\") ||\n                path.endsWith(\"-Summary.db\") ||\n                path.endsWith(\"-Filter.db\") ||\n                path.endsWith(\"-CompressionInfo.db\") ||\n                path.endsWith(\"-Statistics.db\"));\n    }\n\n    private static void nofdbDropSSTableReadPageCache(int fd, String path, long position, int bytesRead)\n    {\n        if (!NOFDB_DROP_PAGE_CACHE_AFTER_SSTABLE_READ || bytesRead <= 0 || fd < 0 || !nofdbIsSSTableComponent(path))\n            return;\n        long alignedStart = position - (position % NOFDB_PAGE_SIZE_BYTES);\n        long end = position + bytesRead;\n        long alignedEnd = ((end + NOFDB_PAGE_SIZE_BYTES - 1) / NOFDB_PAGE_SIZE_BYTES) * NOFDB_PAGE_SIZE_BYTES;\n        long alignedLength = alignedEnd - alignedStart;\n        if (alignedLength > 0)\n            NativeLibrary.trySkipCache(fd, alignedStart, alignedLength, path);\n    }\n\n    public static FileChannel openChannel(File file)\n""",
        "NOFDB_DROP_PAGE_CACHE_AFTER_SSTABLE_READ",
        str(path),
    )
    text = replace_once(
        text,
        """        this.filePath = filePath;\n        this.channel = channel;\n""",
        """        this.filePath = filePath;\n        this.channel = channel;\n        this.fileDescriptor = NativeLibrary.getfd(channel);\n""",
        "this.fileDescriptor = NativeLibrary.getfd(channel)",
        str(path),
    )
    text = replace_once(
        text,
        """        this.filePath = copy.filePath;\n        this.channel = copy.channel;\n""",
        """        this.filePath = copy.filePath;\n        this.channel = copy.channel;\n        this.fileDescriptor = copy.fileDescriptor;\n""",
        "this.fileDescriptor = copy.fileDescriptor",
        str(path),
    )
    text = replace_once(
        text,
        """            // FIXME: consider wrapping in a while loop\n            return channel.read(buffer, position);\n""",
        """            // FIXME: consider wrapping in a while loop\n            int bytesRead = channel.read(buffer, position);\n            nofdbDropSSTableReadPageCache(fileDescriptor, filePath, position, bytesRead);\n            return bytesRead;\n""",
        "nofdbDropSSTableReadPageCache(fileDescriptor",
        str(path),
    )
    text = replace_once(
        text,
        """        return NativeLibrary.getfd(channel);\n""",
        """        return fileDescriptor;\n""",
        "return fileDescriptor;",
        str(path),
    )
    path.write_text(text, encoding="utf-8")


def patch_tree(root: pathlib.Path) -> None:
    java_root = root / "src" / "java" / "org" / "apache" / "cassandra"
    if not java_root.exists():
        raise SystemExit(f"not a Cassandra-family source tree: {root}")
    patch_channel_proxy(java_root / "io" / "util" / "ChannelProxy.java")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True, type=pathlib.Path)
    parser.add_argument("--baseline", choices=["cassandra", "depart"], required=True)
    args = parser.parse_args()

    patch_tree(args.root)
    print(f"patched {args.baseline} SSTable page-cache behavior: {args.root}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
