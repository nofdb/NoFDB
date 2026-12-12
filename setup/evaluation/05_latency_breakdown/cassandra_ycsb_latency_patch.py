#!/usr/bin/env python3
"""Inject NoFDB Cassandra-family latency tracing into Java YCSB."""

from __future__ import annotations

import argparse
import pathlib
import textwrap


def replace_once(text: str, old: str, new: str, marker: str, file_label: str) -> str:
    if marker in text:
        return text
    if old not in text:
        raise SystemExit(f"missing patch anchor {marker!r} in {file_label}")
    return text.replace(old, new, 1)


def upsert_helper_block(text: str, file_label: str) -> str:
    """Install the current client helper, replacing older NoFDB helper versions."""
    begin = "  // NOFDB latency breakdown begin: client trace helper"
    end = "  // NOFDB latency breakdown end: client trace helper"
    if begin in text or end in text:
        if begin not in text or end not in text:
            raise SystemExit(f"incomplete NoFDB helper block in {file_label}")
        start = text.index(begin)
        stop = text.index(end, start) + len(end)
        return text[:start] + HELPER_BLOCK + text[stop:]
    return replace_once(
        text,
        "  private static boolean trace = false;\n",
        "  private static boolean trace = false;\n\n" + HELPER_BLOCK + "\n",
        begin,
        file_label,
    )


HELPER_BLOCK = r'''
  // NOFDB latency breakdown begin: client trace helper
  private static final String NOFDB_TRACE_PAYLOAD_ID = "NOFDB_CLIENT_TRACE_ID";
  private static final String NOFDB_TRACE_PAYLOAD_OP_ID = "NOFDB_CLIENT_OP_ID";
  private static final String NOFDB_TRACE_PAYLOAD_SEND_NS = "NOFDB_CLIENT_SEND_NS";
  private static final String NOFDB_TRACE_PAYLOAD_CLOCK_DOMAIN = "NOFDB_CLIENT_CLOCK_DOMAIN";
  private static final String NOFDB_TRACE_PAYLOAD_NODE_ID = "NOFDB_CLIENT_NODE_ID";
  private static final String NOFDB_TRACE_PAYLOAD_OPERATION = "NOFDB_CLIENT_OPERATION";
  private static final String NOFDB_TRACE_PAYLOAD_KEY = "NOFDB_CLIENT_KEY";

  private static final boolean NOFDB_LATENCY_BREAKDOWN_ENABLED =
      nofdbBoolEnv("NOFDB_CASSANDRA_FAMILY_CLIENT_LATENCY_BREAKDOWN", false) ||
      nofdbBoolEnv("NOFDB_CASSANDRA_FAMILY_LATENCY_BREAKDOWN", false);
  private static final long NOFDB_TRACE_SAMPLE_START_OP =
      Math.max(1L, nofdbLongEnv("NOFDB_CASSANDRA_FAMILY_SAMPLE_START_OP", 1L));
  private static final long NOFDB_TRACE_SAMPLE_LIMIT =
      nofdbLongEnv("NOFDB_CASSANDRA_FAMILY_SAMPLE_LIMIT", 0L);
  private static final String NOFDB_RUN_ID =
      nofdbEnv("NOFDB_CASSANDRA_FAMILY_RUN_ID", "");
  private static final String NOFDB_BASELINE =
      nofdbEnv("NOFDB_CASSANDRA_FAMILY_BASELINE", "cassandra_family");
  private static final String NOFDB_NODE_ID =
      nofdbSanitize(nofdbEnv("NOFDB_CASSANDRA_FAMILY_CLIENT_NODE_ID",
                             nofdbEnv("NOFDB_CASSANDRA_FAMILY_NODE_ID", "client")));
  private static final String NOFDB_PID =
      nofdbSanitize(ManagementFactory.getRuntimeMXBean().getName());
  private static final boolean NOFDB_CLOCK_NATIVE_LOADED = nofdbLoadClockNative();
  private static final String NOFDB_CLOCK_DOMAIN =
      nofdbClockDomain();
  private static final AtomicLong NOFDB_NEXT_TRACE_ID = new AtomicLong();
  private static final PrintWriter NOFDB_LATENCY_WRITER = nofdbOpenLatencyWriter();

  private static final class NoFDBClientTrace {
    private final long traceId;
    private final String operation;
    private final String table;
    private final String key;
    private final long startNs;

    NoFDBClientTrace(long traceId, String operation, String table, String key, long startNs) {
      this.traceId = traceId;
      this.operation = operation;
      this.table = table;
      this.key = key;
      this.startNs = startNs;
    }
  }

  private static ResultSet nofdbExecute(BoundStatement statement,
                                        String operation,
                                        String table,
                                        String key) {
    NoFDBClientTrace traceContext = nofdbStartClientTrace(statement, operation, table, key);
    try {
      ResultSet result = session.execute(statement);
      nofdbFinishClientTrace(traceContext, "ok", "");
      return result;
    } catch (RuntimeException e) {
      nofdbFinishClientTrace(traceContext, "error", e.getClass().getName());
      throw e;
    }
  }

  private static NoFDBClientTrace nofdbStartClientTrace(BoundStatement statement,
                                                        String operation,
                                                        String table,
                                                        String key) {
    if (!NOFDB_LATENCY_BREAKDOWN_ENABLED || NOFDB_LATENCY_WRITER == null || statement == null) {
      return null;
    }

    long traceId = NOFDB_NEXT_TRACE_ID.incrementAndGet();
    if (!nofdbShouldTrace(traceId)) {
      return null;
    }

    long startNs = nofdbNowNs();
    Map<String, ByteBuffer> payload = new HashMap<String, ByteBuffer>();
    payload.put(NOFDB_TRACE_PAYLOAD_ID, nofdbBytes(Long.toString(traceId)));
    payload.put(NOFDB_TRACE_PAYLOAD_OP_ID, nofdbBytes(Long.toString(traceId)));
    payload.put(NOFDB_TRACE_PAYLOAD_SEND_NS, nofdbBytes(Long.toString(startNs)));
    payload.put(NOFDB_TRACE_PAYLOAD_CLOCK_DOMAIN, nofdbBytes(NOFDB_CLOCK_DOMAIN));
    payload.put(NOFDB_TRACE_PAYLOAD_NODE_ID, nofdbBytes(NOFDB_NODE_ID));
    payload.put(NOFDB_TRACE_PAYLOAD_OPERATION, nofdbBytes(operation));
    payload.put(NOFDB_TRACE_PAYLOAD_KEY, nofdbBytes(key));
    statement.setOutgoingPayload(payload);

    NoFDBClientTrace traceContext = new NoFDBClientTrace(traceId, operation, table, key, startNs);
    nofdbLogClientSpan(traceContext, "client_send", startNs, startNs, "ok", "");
    return traceContext;
  }

  private static boolean nofdbShouldTrace(long traceId) {
    if (traceId < NOFDB_TRACE_SAMPLE_START_OP) {
      return false;
    }
    if (NOFDB_TRACE_SAMPLE_LIMIT <= 0) {
      return true;
    }
    return traceId < NOFDB_TRACE_SAMPLE_START_OP + NOFDB_TRACE_SAMPLE_LIMIT;
  }

  private static void nofdbFinishClientTrace(NoFDBClientTrace traceContext,
                                             String status,
                                             String extra) {
    if (traceContext == null || NOFDB_LATENCY_WRITER == null) {
      return;
    }
    long endNs = nofdbNowNs();
    nofdbLogClientSpan(traceContext, "client_return", endNs, endNs, status, extra);
    nofdbLogClientSpan(traceContext, "client_operation", traceContext.startNs, endNs, status, extra);
  }

  private static void nofdbLogClientSpan(NoFDBClientTrace traceContext,
                                         String event,
                                         long startNs,
                                         long endNs,
                                         String status,
                                         String extra) {
    long durationNs = Math.max(endNs - startNs, 0L);
    synchronized (NOFDB_LATENCY_WRITER) {
      NOFDB_LATENCY_WRITER.print("ycsb_client");
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print("client");
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(nofdbClean(event));
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(traceContext.traceId);
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(traceContext.traceId);
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(startNs);
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(endNs);
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(durationNs);
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(NOFDB_CLOCK_DOMAIN);
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(NOFDB_NODE_ID);
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(NOFDB_PID);
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(nofdbClean(NOFDB_BASELINE));
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(nofdbClean(NOFDB_RUN_ID));
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(nofdbClean(traceContext.table));
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(nofdbClean(traceContext.key));
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print("");
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print("");
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print("");
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print("");
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print("client");
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.print(nofdbClean(status));
      NOFDB_LATENCY_WRITER.print('\t');
      NOFDB_LATENCY_WRITER.println(nofdbClean("operation=" + traceContext.operation + " " + extra));
      NOFDB_LATENCY_WRITER.flush();
    }
  }

  private static PrintWriter nofdbOpenLatencyWriter() {
    if (!NOFDB_LATENCY_BREAKDOWN_ENABLED) {
      return null;
    }
    String dirText = nofdbEnv("NOFDB_CASSANDRA_FAMILY_CLIENT_BREAKDOWN_DIR", "");
    if (dirText.length() == 0) {
      return null;
    }
    try {
      File dir = new File(dirText);
      if (!dir.exists() && !dir.mkdirs()) {
        return null;
      }
      String outputName = "cassandra_family_client_" + NOFDB_BASELINE
          + "_" + NOFDB_NODE_ID + "_" + NOFDB_PID + ".tsv";
      File out = new File(dir, outputName);
      PrintWriter writer = new PrintWriter(new FileWriter(out, true));
      if (out.length() == 0) {
        writer.println("source\trole\tevent\top_id\ttrace_id\tstart_ns\tend_ns"
            + "\tduration_ns\tclock_domain\tnode_id\tpid\tbaseline\trun_id"
            + "\tkeyspace\tkey_token\tcoordinator\tnatural_endpoints"
            + "\tconsistency\tendpoint\tcopy_role\tstatus\textra");
        writer.flush();
      }
      return writer;
    } catch (IOException e) {
      return null;
    }
  }

  private static ByteBuffer nofdbBytes(String value) {
    return ByteBuffer.wrap(nofdbSafe(value).getBytes(StandardCharsets.UTF_8));
  }

  private static native long nofdbClockRealtimeNs();

  private static boolean nofdbLoadClockNative() {
    String explicitLib = nofdbEnv("NOFDB_EVAL_SYNC_CLOCK_LIB", "");
    if (explicitLib.length() > 0) {
      try {
        System.load(explicitLib);
        return true;
      } catch (Throwable t) {
        return false;
      }
    }
    try {
      System.loadLibrary("nofdb_eval_sync_clock");
      return true;
    } catch (Throwable t) {
      return false;
    }
  }

  private static long nofdbNowNs() {
    if (NOFDB_CLOCK_NATIVE_LOADED) {
      long value = nofdbClockRealtimeNs();
      if (value > 0) {
        return value;
      }
    }
    return System.currentTimeMillis() * 1000000L;
  }

  private static String nofdbClockDomain() {
    String prefix = NOFDB_CLOCK_NATIVE_LOADED ? "ptp_realtime:ycsb_client:" : "fallback_realtime_ms:ycsb_client:";
    return prefix + NOFDB_NODE_ID + ":" + NOFDB_PID;
  }

  private static String nofdbEnv(String key, String defaultValue) {
    String value = System.getenv(key);
    return value == null || value.length() == 0 ? defaultValue : value;
  }

  private static boolean nofdbBoolEnv(String key, boolean defaultValue) {
    String value = nofdbEnv(key, defaultValue ? "1" : "0").toLowerCase();
    return value.equals("1") || value.equals("true") || value.equals("yes") || value.equals("on");
  }

  private static long nofdbLongEnv(String key, long defaultValue) {
    try {
      return Long.parseLong(nofdbEnv(key, Long.toString(defaultValue)));
    } catch (NumberFormatException e) {
      return defaultValue;
    }
  }

  private static String nofdbSafe(Object value) {
    return value == null ? "" : value.toString();
  }

  private static String nofdbClean(Object value) {
    return nofdbSafe(value).replace('\t', ' ').replace('\n', ' ').replace('\r', ' ');
  }

  private static String nofdbSanitize(String value) {
    String cleaned = nofdbSafe(value).replaceAll("[^A-Za-z0-9_.-]", "_");
    return cleaned.length() == 0 ? "unknown" : cleaned;
  }
  // NOFDB latency breakdown end: client trace helper
'''.rstrip()


def patch_cassandra_cql_client(path: pathlib.Path) -> None:
    text = path.read_text(encoding="utf-8")
    replacements = {
        "nofdbLatencyBreakdownEnabled": "NOFDB_LATENCY_BREAKDOWN_ENABLED",
        "nofdbTraceSampleStartOp": "NOFDB_TRACE_SAMPLE_START_OP",
        "nofdbTraceSampleLimit": "NOFDB_TRACE_SAMPLE_LIMIT",
        "nofdbRunId": "NOFDB_RUN_ID",
        "nofdbBaseline": "NOFDB_BASELINE",
        "nofdbNodeId": "NOFDB_NODE_ID",
        "nofdbPid": "NOFDB_PID",
        "nofdbClockDomain": "NOFDB_CLOCK_DOMAIN",
        "nofdbNextTraceId": "NOFDB_NEXT_TRACE_ID",
        "nofdbLatencyWriter": "NOFDB_LATENCY_WRITER",
        "    final long traceId;": "    private final long traceId;",
        "    final String operation;": "    private final String operation;",
        "    final String table;": "    private final String table;",
        "    final String key;": "    private final String key;",
        "    final long startNs;": "    private final long startNs;",
        (
            '      File out = new File(dir, "cassandra_family_client_" + NOFDB_BASELINE + "_" '
            '+ NOFDB_NODE_ID + "_" + NOFDB_PID + ".tsv");'
        ): (
            '      String outputName = "cassandra_family_client_" + NOFDB_BASELINE\n'
            '          + "_" + NOFDB_NODE_ID + "_" + NOFDB_PID + ".tsv";\n'
            "      File out = new File(dir, outputName);"
        ),
        (
            '        writer.println("source\\trole\\tevent\\top_id\\ttrace_id\\tstart_ns\\tend_ns'
            '\\tduration_ns\\tclock_domain\\tnode_id\\tpid\\tbaseline\\trun_id\\tkeyspace'
            '\\tkey_token\\tcoordinator\\tnatural_endpoints\\tconsistency\\tendpoint'
            '\\tcopy_role\\tstatus\\textra");'
        ): (
            '        writer.println("source\\trole\\tevent\\top_id\\ttrace_id\\tstart_ns\\tend_ns"\n'
            '            + "\\tduration_ns\\tclock_domain\\tnode_id\\tpid\\tbaseline\\trun_id"\n'
            '            + "\\tkeyspace\\tkey_token\\tcoordinator\\tnatural_endpoints"\n'
            '            + "\\tconsistency\\tendpoint\\tcopy_role\\tstatus\\textra");'
        ),
    }
    for old, new in replacements.items():
        text = text.replace(old, new)
    text = replace_once(
        text,
        "import java.nio.ByteBuffer;\n",
        "import java.io.File;\n"
        "import java.io.FileWriter;\n"
        "import java.io.IOException;\n"
        "import java.io.PrintWriter;\n"
        "import java.lang.management.ManagementFactory;\n"
        "import java.nio.ByteBuffer;\n"
        "import java.nio.charset.StandardCharsets;\n",
        "ManagementFactory",
        str(path),
    )
    text = replace_once(
        text,
        "import java.util.concurrent.atomic.AtomicInteger;\n",
        "import java.util.concurrent.atomic.AtomicInteger;\n"
        "import java.util.concurrent.atomic.AtomicLong;\n",
        "AtomicLong",
        str(path),
    )
    text = upsert_helper_block(text, str(path))
    text = replace_once(
        text,
        "      ResultSet rs = session.execute(stmt.bind(key));\n",
        "      BoundStatement boundStmt = stmt.bind(key);\n"
        "      ResultSet rs = nofdbExecute(boundStmt, \"READ\", table, key);\n",
        "nofdbExecute(boundStmt, \"READ\"",
        str(path),
    )
    text = replace_once(
        text,
        "      ResultSet rs = session.execute(stmt.bind(startkey, Integer.valueOf(recordcount)));\n",
        "      BoundStatement boundStmt = stmt.bind(startkey, Integer.valueOf(recordcount));\n"
        "      ResultSet rs = nofdbExecute(boundStmt, \"SCAN\", table, startkey);\n",
        "nofdbExecute(boundStmt, \"SCAN\"",
        str(path),
    )
    text = replace_once(
        text,
        "      session.execute(boundStmt);\n\n      return Status.OK;\n",
        "      nofdbExecute(boundStmt, \"UPDATE\", table, key);\n\n      return Status.OK;\n",
        "nofdbExecute(boundStmt, \"UPDATE\"",
        str(path),
    )
    text = replace_once(
        text,
        "      session.execute(boundStmt);\n\n      return Status.OK;\n",
        "      nofdbExecute(boundStmt, \"INSERT\", table, key);\n\n      return Status.OK;\n",
        "nofdbExecute(boundStmt, \"INSERT\"",
        str(path),
    )
    text = replace_once(
        text,
        "      session.execute(stmt.bind(key));\n\n      return Status.OK;\n",
        "      BoundStatement boundStmt = stmt.bind(key);\n"
        "      nofdbExecute(boundStmt, \"DELETE\", table, key);\n\n      return Status.OK;\n",
        "nofdbExecute(boundStmt, \"DELETE\"",
        str(path),
    )
    path.write_text(text, encoding="utf-8")


def patch_tree(root: pathlib.Path) -> None:
    client_path = root / "cassandra" / "src" / "main" / "java" / "site" / "ycsb" / "db" / "CassandraCQLClient.java"
    if not client_path.exists():
        raise SystemExit(f"missing YCSB CassandraCQLClient.java under {root}")
    patch_cassandra_cql_client(client_path)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True, type=pathlib.Path)
    args = parser.parse_args()

    patch_tree(args.root)
    print(f"patched Java YCSB Cassandra CQL client: {args.root}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
