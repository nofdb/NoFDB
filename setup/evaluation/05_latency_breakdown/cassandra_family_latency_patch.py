#!/usr/bin/env python3
"""Inject NoFDB latency-breakdown tracing into a Cassandra-family deploy tree."""

from __future__ import annotations

import argparse
import pathlib
import textwrap


HELPER_SOURCE = r'''
package org.apache.cassandra.utils;

import java.io.File;
import java.io.FileWriter;
import java.io.IOException;
import java.io.PrintWriter;
import java.lang.management.ManagementFactory;
import java.net.InetAddress;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;

import org.apache.cassandra.db.ConsistencyLevel;
import org.apache.cassandra.db.IMutation;
import org.apache.cassandra.db.Mutation;
import org.apache.cassandra.db.ReadCommand;
import org.apache.cassandra.net.MessageIn;
import org.apache.cassandra.net.MessageOut;

/**
 * NoFDB experiment-05 latency-breakdown helper.
 *
 * This class is injected only into deploy roots for dedicated breakdown runs.
 * It is disabled by default and intentionally uses environment variables so
 * normal Cassandra/DEPART baselines do not need extra JVM arguments.
 */
public final class NoFDBLatencyBreakdown
{
    private static final String TRACE_ID_PARAM = "NOFDB_TRACE_ID";
    private static final String OP_ID_PARAM = "NOFDB_OP_ID";
    private static final String COORDINATOR_PARAM = "NOFDB_COORDINATOR";
    private static final String ENDPOINTS_PARAM = "NOFDB_NATURAL_ENDPOINTS";
    private static final String KEYSPACE_PARAM = "NOFDB_KEYSPACE";
    private static final String KEY_TOKEN_PARAM = "NOFDB_KEY_TOKEN";
    private static final String CONSISTENCY_PARAM = "NOFDB_CONSISTENCY";
    private static final String CLIENT_TRACE_ID_PAYLOAD = "NOFDB_CLIENT_TRACE_ID";
    private static final String CLIENT_OP_ID_PAYLOAD = "NOFDB_CLIENT_OP_ID";
    private static final String CLIENT_SEND_NS_PAYLOAD = "NOFDB_CLIENT_SEND_NS";
    private static final String CLIENT_CLOCK_DOMAIN_PAYLOAD = "NOFDB_CLIENT_CLOCK_DOMAIN";
    private static final String CLIENT_NODE_ID_PAYLOAD = "NOFDB_CLIENT_NODE_ID";
    private static final String CLIENT_OPERATION_PAYLOAD = "NOFDB_CLIENT_OPERATION";
    private static final String CLIENT_KEY_PAYLOAD = "NOFDB_CLIENT_KEY";

    private static final boolean ENABLED = boolEnv("NOFDB_CASSANDRA_FAMILY_LATENCY_BREAKDOWN", false);
    private static final boolean REQUIRE_CLIENT_TRACE = boolEnv("NOFDB_CASSANDRA_FAMILY_REQUIRE_CLIENT_TRACE", false);
    private static final String RUN_ID = env("NOFDB_CASSANDRA_FAMILY_RUN_ID", "");
    private static final String BASELINE = env("NOFDB_CASSANDRA_FAMILY_BASELINE", "cassandra_family");
    private static final String NODE_ID = sanitize(env("NOFDB_CASSANDRA_FAMILY_NODE_ID", "node"));
    private static final long SAMPLE_START_OP = Math.max(1L, longEnv("NOFDB_CASSANDRA_FAMILY_SAMPLE_START_OP", 1L));
    private static final long SAMPLE_LIMIT = longEnv("NOFDB_CASSANDRA_FAMILY_SAMPLE_LIMIT", 0L);
    private static final String PID = sanitize(ManagementFactory.getRuntimeMXBean().getName());
    private static final boolean CLOCK_NATIVE_LOADED = loadClockNative();
    private static final String CLOCK_DOMAIN = clockDomain();

    private static final AtomicLong NEXT_TRACE_ID = new AtomicLong();
    private static final ConcurrentHashMap<Integer, TraceContext> MUTATIONS = new ConcurrentHashMap<>();
    private static final ConcurrentHashMap<Integer, TraceContext> READ_COMMANDS = new ConcurrentHashMap<>();
    private static final ConcurrentHashMap<Integer, TraceContext> HANDLERS = new ConcurrentHashMap<>();
    private static final ConcurrentHashMap<String, Long> LOCAL_STARTS = new ConcurrentHashMap<>();
    private static final ConcurrentHashMap<String, Long> REMOTE_STARTS = new ConcurrentHashMap<>();
    private static final ThreadLocal<CqlRequestContext> CQL_CONTEXT = new ThreadLocal<>();

    private static final PrintWriter WRITER = openWriter();

    public static final class TraceContext
    {
        public final long traceId;
        public final long opId;
        public final String keyspace;
        public final String keyToken;
        public final String coordinator;
        public final String naturalEndpoints;
        public final String consistency;

        TraceContext(long traceId,
                     long opId,
                     String keyspace,
                     String keyToken,
                     String coordinator,
                     String naturalEndpoints,
                     String consistency)
        {
            this.traceId = traceId;
            this.opId = opId;
            this.keyspace = keyspace;
            this.keyToken = keyToken;
            this.coordinator = coordinator;
            this.naturalEndpoints = naturalEndpoints;
            this.consistency = consistency;
        }
    }

    private static final class CqlRequestContext
    {
        final long traceId;
        final long opId;
        final long clientSendNs;
        final long requestReceivedNs;
        final String clientClockDomain;
        final String clientNodeId;
        final String clientOperation;
        final String clientKey;
        final String requestType;
        TraceContext traceContext;
        boolean responseLogged;

        CqlRequestContext(long traceId,
                          long opId,
                          long clientSendNs,
                          long requestReceivedNs,
                          String clientClockDomain,
                          String clientNodeId,
                          String clientOperation,
                          String clientKey,
                          String requestType)
        {
            this.traceId = traceId;
            this.opId = opId;
            this.clientSendNs = clientSendNs;
            this.requestReceivedNs = requestReceivedNs;
            this.clientClockDomain = clientClockDomain;
            this.clientNodeId = clientNodeId;
            this.clientOperation = clientOperation;
            this.clientKey = clientKey;
            this.requestType = requestType;
        }
    }

    private NoFDBLatencyBreakdown()
    {
    }

    public static boolean isEnabled()
    {
        return ENABLED && WRITER != null;
    }

    public static TraceContext createMutationTrace(IMutation mutation,
                                                   InetAddress coordinator,
                                                   Iterable<InetAddress> naturalEndpoints,
                                                   Iterable<InetAddress> pendingEndpoints,
                                                   ConsistencyLevel consistency)
    {
        if (!isEnabled() || !(mutation instanceof Mutation))
            return null;

        CqlRequestContext cqlContext = CQL_CONTEXT.get();
        if (REQUIRE_CLIENT_TRACE && cqlContext == null)
            return null;

        long traceId;
        long opId;
        if (cqlContext != null)
        {
            traceId = cqlContext.traceId;
            opId = cqlContext.opId;
        }
        else
        {
            traceId = NEXT_TRACE_ID.incrementAndGet();
            opId = traceId;
            if (!shouldTrace(traceId))
                return null;
        }

        Mutation realMutation = (Mutation) mutation;
        String endpoints = joinEndpoints(naturalEndpoints, pendingEndpoints);
        TraceContext context = new TraceContext(traceId,
                                                opId,
                                                realMutation.getKeyspaceName(),
                                                safe(realMutation.key().getToken()),
                                                host(coordinator),
                                                endpoints,
                                                consistency == null ? "" : consistency.name());
        if (cqlContext != null)
        {
            cqlContext.traceContext = context;
            logSpan(context,
                    "coordinator",
                    "coordinator",
                    "cql_request_received",
                    cqlContext.requestReceivedNs,
                    cqlContext.requestReceivedNs,
                    coordinator,
                    "ok",
                    "request_type=" + cqlContext.requestType +
                    " client_send_ns=" + cqlContext.clientSendNs +
                    " client_clock_domain=" + cqlContext.clientClockDomain +
                    " client_node_id=" + cqlContext.clientNodeId +
                    " client_operation=" + cqlContext.clientOperation +
                    " client_key=" + cqlContext.clientKey);
        }
        attachMutation(realMutation, context);
        logPoint(context,
                 "coordinator",
                 "coordinator",
                 "coordinator_trace_create",
                 coordinator,
                 "ok",
                 "endpoints=" + endpoints);
        return context;
    }

    public static TraceContext createReadTrace(ReadCommand command,
                                               Iterable<InetAddress> targetReplicas,
                                               ConsistencyLevel consistency)
    {
        if (!isEnabled() || command == null)
            return null;

        CqlRequestContext cqlContext = CQL_CONTEXT.get();
        if (REQUIRE_CLIENT_TRACE && cqlContext == null)
            return null;

        long traceId;
        long opId;
        if (cqlContext != null)
        {
            traceId = cqlContext.traceId;
            opId = cqlContext.opId;
        }
        else
        {
            traceId = NEXT_TRACE_ID.incrementAndGet();
            opId = traceId;
            if (!shouldTrace(traceId))
                return null;
        }

        String endpoints = joinEndpoints(targetReplicas, null);
        String keyspace = "";
        try
        {
            keyspace = command.metadata() == null ? "" : command.metadata().ksName;
        }
        catch (RuntimeException e)
        {
            keyspace = "";
        }

        TraceContext context = new TraceContext(traceId,
                                                opId,
                                                keyspace,
                                                cqlContext == null ? "" : cqlContext.clientKey,
                                                host(FBUtilities.getBroadcastAddress()),
                                                endpoints,
                                                consistency == null ? "" : consistency.name());
        if (cqlContext != null)
            cqlContext.traceContext = context;
        attachReadCommand(command, context);
        logPoint(context,
                 "coordinator",
                 "coordinator",
                 "read_trace_create",
                 FBUtilities.getBroadcastAddress(),
                 "ok",
                 "target_replicas=" + endpoints);
        return context;
    }

    public static void beginCqlRequest(Map<String, ByteBuffer> customPayload,
                                       String requestType,
                                       long queryStartNanoTime)
    {
        if (!isEnabled())
            return;
        if (customPayload == null)
        {
            CQL_CONTEXT.remove();
            return;
        }
        String traceIdText = stringPayload(customPayload, CLIENT_TRACE_ID_PAYLOAD);
        if (traceIdText.length() == 0)
        {
            CQL_CONTEXT.remove();
            return;
        }
        try
        {
            long traceId = Long.parseLong(traceIdText);
            if (traceId <= 0)
            {
                CQL_CONTEXT.remove();
                return;
            }
            long opId = parseLong(stringPayload(customPayload, CLIENT_OP_ID_PAYLOAD), traceId);
            long clientSendNs = parseLong(stringPayload(customPayload, CLIENT_SEND_NS_PAYLOAD), 0L);
            String clientClockDomain = stringPayload(customPayload, CLIENT_CLOCK_DOMAIN_PAYLOAD);
            String clientNodeId = stringPayload(customPayload, CLIENT_NODE_ID_PAYLOAD);
            String clientOperation = stringPayload(customPayload, CLIENT_OPERATION_PAYLOAD);
            String clientKey = stringPayload(customPayload, CLIENT_KEY_PAYLOAD);
            long requestReceivedNs = nowNs();
            CQL_CONTEXT.set(new CqlRequestContext(traceId,
                                                  opId,
                                                  clientSendNs,
                                                  requestReceivedNs,
                                                  clientClockDomain,
                                                  clientNodeId,
                                                  clientOperation,
                                                  clientKey,
                                                  requestType));
            if ("READ".equals(clientOperation))
            {
                TraceContext readContext = new TraceContext(traceId,
                                                            opId,
                                                            "",
                                                            clientKey,
                                                            host(FBUtilities.getBroadcastAddress()),
                                                            "",
                                                            "");
                logSpan(readContext,
                        "coordinator",
                        "coordinator",
                        "cql_request_received",
                        requestReceivedNs,
                        requestReceivedNs,
                        FBUtilities.getBroadcastAddress(),
                        "ok",
                        "request_type=" + requestType +
                        " client_send_ns=" + clientSendNs +
                        " client_clock_domain=" + clientClockDomain +
                        " client_node_id=" + clientNodeId +
                        " client_operation=" + clientOperation +
                        " client_key=" + clientKey);
            }
        }
        catch (NumberFormatException e)
        {
            CQL_CONTEXT.remove();
        }
    }

    public static void endCqlRequest(String status, String extra)
    {
        if (!isEnabled())
            return;
        CqlRequestContext cqlContext = CQL_CONTEXT.get();
        if (cqlContext == null || cqlContext.responseLogged)
            return;
        cqlContext.responseLogged = true;
        TraceContext context = cqlContext.traceContext;
        if (context == null)
        {
            context = new TraceContext(cqlContext.traceId,
                                       cqlContext.opId,
                                       "",
                                       cqlContext.clientKey,
                                       host(FBUtilities.getBroadcastAddress()),
                                       "",
                                       "");
        }
        long now = nowNs();
        logSpan(context,
                "coordinator",
                "coordinator",
                "cql_response_ready",
                now,
                now,
                FBUtilities.getBroadcastAddress(),
                status,
                "request_type=" + cqlContext.requestType +
                " client_send_ns=" + cqlContext.clientSendNs +
                " client_clock_domain=" + cqlContext.clientClockDomain +
                " client_node_id=" + cqlContext.clientNodeId +
                " client_operation=" + cqlContext.clientOperation +
                " client_key=" + cqlContext.clientKey +
                " " + safe(extra));
    }

    public static void clearCqlRequest()
    {
        CQL_CONTEXT.remove();
    }

    public static void attachMutation(Mutation mutation, TraceContext context)
    {
        if (!isEnabled() || mutation == null || context == null)
            return;
        MUTATIONS.put(System.identityHashCode(mutation), context);
    }

    public static TraceContext traceForMutation(IMutation mutation)
    {
        if (!isEnabled() || mutation == null)
            return null;
        return MUTATIONS.get(System.identityHashCode(mutation));
    }

    public static void attachReadCommand(ReadCommand command, TraceContext context)
    {
        if (!isEnabled() || command == null || context == null)
            return;
        READ_COMMANDS.put(System.identityHashCode(command), context);
    }

    public static TraceContext traceForReadCommand(ReadCommand command)
    {
        if (!isEnabled() || command == null)
            return null;
        return READ_COMMANDS.get(System.identityHashCode(command));
    }

    public static void registerHandler(Object handler, TraceContext context)
    {
        if (!isEnabled() || handler == null || context == null)
            return;
        HANDLERS.put(System.identityHashCode(handler), context);
    }

    public static <T> MessageOut<T> attachTrace(MessageOut<T> message, TraceContext context)
    {
        if (!isEnabled() || message == null || context == null)
            return message;
        return message.withParameter(TRACE_ID_PARAM, bytes(Long.toString(context.traceId)))
                      .withParameter(OP_ID_PARAM, bytes(Long.toString(context.opId)))
                      .withParameter(COORDINATOR_PARAM, bytes(context.coordinator))
                      .withParameter(ENDPOINTS_PARAM, bytes(context.naturalEndpoints))
                      .withParameter(KEYSPACE_PARAM, bytes(context.keyspace))
                      .withParameter(KEY_TOKEN_PARAM, bytes(context.keyToken))
                      .withParameter(CONSISTENCY_PARAM, bytes(context.consistency));
    }

    public static TraceContext traceFromMessage(MessageIn<Mutation> message)
    {
        if (!isEnabled() || message == null)
            return null;
        return traceFromParameters(message.parameters);
    }

    public static TraceContext traceFromReadMessage(MessageIn<ReadCommand> message)
    {
        if (!isEnabled() || message == null)
            return null;
        return traceFromParameters(message.parameters);
    }

    private static TraceContext traceFromParameters(Map<String, byte[]> parameters)
    {
        String traceIdText = stringParam(parameters, TRACE_ID_PARAM);
        if (traceIdText.length() == 0)
            return null;
        try
        {
            long traceId = Long.parseLong(traceIdText);
            long opId = parseLong(stringParam(parameters, OP_ID_PARAM), traceId);
            return new TraceContext(traceId,
                                    opId,
                                    stringParam(parameters, KEYSPACE_PARAM),
                                    stringParam(parameters, KEY_TOKEN_PARAM),
                                    stringParam(parameters, COORDINATOR_PARAM),
                                    stringParam(parameters, ENDPOINTS_PARAM),
                                    stringParam(parameters, CONSISTENCY_PARAM));
        }
        catch (NumberFormatException e)
        {
            return null;
        }
    }

    public static void logLocalBranchStart(TraceContext context, InetAddress endpoint)
    {
        if (!isEnabled() || context == null)
            return;
        long now = nowNs();
        LOCAL_STARTS.put(Long.toString(context.traceId), now);
        logSpan(context,
                "coordinator",
                copyRoleForEndpoint(context, endpoint),
                "local_branch_start",
                now,
                now,
                endpoint,
                "ok",
                "");
    }

    public static void logRemoteSend(TraceContext context, InetAddress endpoint, int callbackId, long startNs, long endNs)
    {
        if (!isEnabled() || context == null)
            return;
        REMOTE_STARTS.put(remoteKey(context, endpoint), startNs);
        logSpan(context,
                "coordinator",
                copyRoleForEndpoint(context, endpoint),
                "remote_send",
                startNs,
                endNs,
                endpoint,
                "ok",
                "callback_id=" + callbackId);
    }

    public static void logHandlerResponse(Object handler, InetAddress from)
    {
        if (!isEnabled() || handler == null)
            return;
        TraceContext context = HANDLERS.get(System.identityHashCode(handler));
        if (context == null)
            return;

        long now = nowNs();
        if (from == null)
        {
            Long start = LOCAL_STARTS.get(Long.toString(context.traceId));
            if (start == null)
                start = now;
            logSpan(context,
                    "coordinator",
                    copyRoleForEndpoint(context, FBUtilities.getBroadcastAddress()),
                    "local_branch",
                    start,
                    now,
                    FBUtilities.getBroadcastAddress(),
                    "ok",
                    "");
        }
        else
        {
            Long start = REMOTE_STARTS.get(remoteKey(context, from));
            if (start == null)
                start = now;
            logSpan(context,
                    "coordinator",
                    copyRoleForEndpoint(context, from),
                    "remote_branch",
                    start,
                    now,
                    from,
                    "ok",
                    "");
        }
    }

    public static void logHandlerComplete(Object handler)
    {
        if (!isEnabled() || handler == null)
            return;
        TraceContext context = HANDLERS.get(System.identityHashCode(handler));
        if (context == null)
            return;
        long now = nowNs();
        logSpan(context,
                "coordinator",
                "coordinator",
                "handler_complete",
                now,
                now,
                FBUtilities.getBroadcastAddress(),
                "ok",
                "");
    }

    public static void logMutationSpan(Mutation mutation, String event, long startNs, long endNs, String extra)
    {
        if (!isEnabled() || mutation == null)
            return;
        TraceContext context = traceForMutation(mutation);
        if (context == null)
            return;
        InetAddress local = FBUtilities.getBroadcastAddress();
        logSpan(context,
                "replica",
                copyRoleForEndpoint(context, local),
                event,
                startNs,
                endNs,
                local,
                "ok",
                extra == null ? "" : extra);
    }

    public static void logReadRemoteSend(TraceContext context,
                                         InetAddress endpoint,
                                         boolean digest,
                                         long startNs,
                                         long endNs)
    {
        if (!isEnabled() || context == null)
            return;
        REMOTE_STARTS.put(remoteKey(context, endpoint), startNs);
        logSpan(context,
                "coordinator",
                copyRoleForEndpoint(context, endpoint),
                digest ? "read_remote_digest_send" : "read_remote_data_send",
                startNs,
                endNs,
                endpoint,
                "ok",
                "digest=" + digest);
    }

    public static void logReadLocalEnqueue(TraceContext context, InetAddress endpoint, boolean digest)
    {
        if (!isEnabled() || context == null)
            return;
        long now = nowNs();
        LOCAL_STARTS.put(Long.toString(context.traceId), now);
        logSpan(context,
                "coordinator",
                copyRoleForEndpoint(context, endpoint),
                digest ? "read_local_digest_enqueue" : "read_local_data_enqueue",
                now,
                now,
                endpoint,
                "ok",
                "digest=" + digest);
    }

    public static void logReadRemoteReceive(TraceContext context, InetAddress from, boolean digest)
    {
        if (!isEnabled() || context == null)
            return;
        logPoint(context,
                 "replica",
                 "",
                 digest ? "read_remote_digest_received" : "read_remote_data_received",
                 FBUtilities.getBroadcastAddress(),
                 "ok",
                 "digest=" + digest + " from=" + from);
    }

    public static void logReadKvEngine(TraceContext context,
                                       InetAddress endpoint,
                                       boolean digest,
                                       long startNs,
                                       long endNs,
                                       String path)
    {
        if (!isEnabled() || context == null)
            return;
        logSpan(context,
                "replica",
                copyRoleForEndpoint(context, endpoint),
                "read_kv_engine",
                startNs,
                endNs,
                endpoint,
                "ok",
                "digest=" + digest + " path=" + safe(path));
    }

    public static void logReadRemoteReplySend(TraceContext context,
                                              InetAddress replyTo,
                                              boolean digest,
                                              long startNs,
                                              long endNs)
    {
        if (!isEnabled() || context == null)
            return;
        logSpan(context,
                "replica",
                "",
                digest ? "read_remote_digest_reply_send" : "read_remote_data_reply_send",
                startNs,
                endNs,
                FBUtilities.getBroadcastAddress(),
                "ok",
                "digest=" + digest + " reply_to=" + replyTo);
    }

    public static void logReadResponseReceived(Object handler, InetAddress from)
    {
        if (!isEnabled() || handler == null)
            return;
        TraceContext context = HANDLERS.get(System.identityHashCode(handler));
        if (context == null)
            return;
        long now = nowNs();
        logSpan(context,
                "coordinator",
                copyRoleForEndpoint(context, from),
                "read_response_received",
                now,
                now,
                from,
                "ok",
                "from=" + from);
    }

    public static void logPoint(TraceContext context,
                                String source,
                                String role,
                                String event,
                                InetAddress endpoint,
                                String status,
                                String extra)
    {
        long now = nowNs();
        logSpan(context, source, role, event, now, now, endpoint, status, extra);
    }

    public static void logSpan(TraceContext context,
                               String source,
                               String role,
                               String event,
                               long startNs,
                               long endNs,
                               InetAddress endpoint,
                               String status,
                               String extra)
    {
        if (!isEnabled() || context == null)
            return;
        long duration = Math.max(endNs - startNs, 0L);
        String endpointText = host(endpoint);
        String copyRole = role == null || role.length() == 0 ? copyRoleForEndpoint(context, endpoint) : role;
        synchronized (WRITER)
        {
            WRITER.print(clean(source));
            WRITER.print('\t');
            WRITER.print(clean(copyRole));
            WRITER.print('\t');
            WRITER.print(clean(event));
            WRITER.print('\t');
            WRITER.print(context.opId);
            WRITER.print('\t');
            WRITER.print(context.traceId);
            WRITER.print('\t');
            WRITER.print(startNs);
            WRITER.print('\t');
            WRITER.print(endNs);
            WRITER.print('\t');
            WRITER.print(duration);
            WRITER.print('\t');
            WRITER.print(CLOCK_DOMAIN);
            WRITER.print('\t');
            WRITER.print(NODE_ID);
            WRITER.print('\t');
            WRITER.print(PID);
            WRITER.print('\t');
            WRITER.print(clean(BASELINE));
            WRITER.print('\t');
            WRITER.print(clean(RUN_ID));
            WRITER.print('\t');
            WRITER.print(clean(context.keyspace));
            WRITER.print('\t');
            WRITER.print(clean(context.keyToken));
            WRITER.print('\t');
            WRITER.print(clean(context.coordinator));
            WRITER.print('\t');
            WRITER.print(clean(context.naturalEndpoints));
            WRITER.print('\t');
            WRITER.print(clean(context.consistency));
            WRITER.print('\t');
            WRITER.print(clean(endpointText));
            WRITER.print('\t');
            WRITER.print(clean(copyRoleForEndpoint(context, endpoint)));
            WRITER.print('\t');
            WRITER.print(clean(status));
            WRITER.print('\t');
            WRITER.println(clean(extra));
            WRITER.flush();
        }
    }

    private static PrintWriter openWriter()
    {
        if (!ENABLED)
            return null;
        String dirText = env("NOFDB_CASSANDRA_FAMILY_BREAKDOWN_DIR", "");
        if (dirText.length() == 0)
            return null;
        try
        {
            File dir = new File(dirText);
            if (!dir.exists() && !dir.mkdirs())
                return null;
            File out = new File(dir, "cassandra_family_" + sanitize(BASELINE) + "_" + NODE_ID + "_" + PID + ".tsv");
            PrintWriter writer = new PrintWriter(new FileWriter(out, true));
            if (out.length() == 0)
            {
                writer.println("source\trole\tevent\top_id\ttrace_id\tstart_ns\tend_ns\tduration_ns\tclock_domain\tnode_id\tpid\tbaseline\trun_id\tkeyspace\tkey_token\tcoordinator\tnatural_endpoints\tconsistency\tendpoint\tcopy_role\tstatus\textra");
                writer.flush();
            }
            return writer;
        }
        catch (IOException e)
        {
            return null;
        }
    }

    private static String joinEndpoints(Iterable<InetAddress> naturalEndpoints, Iterable<InetAddress> pendingEndpoints)
    {
        List<String> values = new ArrayList<>();
        if (naturalEndpoints != null)
        {
            for (InetAddress endpoint : naturalEndpoints)
                values.add(host(endpoint));
        }
        if (pendingEndpoints != null)
        {
            for (InetAddress endpoint : pendingEndpoints)
                values.add(host(endpoint));
        }
        return join(values, ",");
    }

    private static String copyRoleForEndpoint(TraceContext context, InetAddress endpoint)
    {
        String endpointText = host(endpoint);
        if (endpointText.length() == 0 || context == null || context.naturalEndpoints == null)
            return "unknown_copy";
        String[] endpoints = context.naturalEndpoints.split(",");
        for (int i = 0; i < endpoints.length; i++)
        {
            if (endpointText.equals(endpoints[i]))
            {
                if (i == 0)
                    return "primary_copy";
                return "secondary_copy_" + i;
            }
        }
        return "coordinator";
    }

    private static String remoteKey(TraceContext context, InetAddress endpoint)
    {
        return context.traceId + "|" + host(endpoint);
    }

    private static byte[] bytes(String value)
    {
        return safe(value).getBytes(StandardCharsets.UTF_8);
    }

    private static native long nofdbClockRealtimeNs();

    private static boolean loadClockNative()
    {
        String explicitLib = env("NOFDB_EVAL_SYNC_CLOCK_LIB", "");
        if (explicitLib.length() > 0)
        {
            try
            {
                System.load(explicitLib);
                return true;
            }
            catch (Throwable t)
            {
                return false;
            }
        }

        try
        {
            System.loadLibrary("nofdb_eval_sync_clock");
            return true;
        }
        catch (Throwable t)
        {
            return false;
        }
    }

    public static long nowNs()
    {
        if (CLOCK_NATIVE_LOADED)
        {
            long value = nofdbClockRealtimeNs();
            if (value > 0)
                return value;
        }
        return System.currentTimeMillis() * 1000000L;
    }

    private static String clockDomain()
    {
        String prefix = CLOCK_NATIVE_LOADED ? "ptp_realtime:" : "fallback_realtime_ms:";
        return prefix + NODE_ID + ":" + PID;
    }

    private static String stringParam(Map<String, byte[]> parameters, String key)
    {
        if (parameters == null)
            return "";
        byte[] value = parameters.get(key);
        if (value == null)
            return "";
        return new String(value, StandardCharsets.UTF_8);
    }

    private static String stringPayload(Map<String, ByteBuffer> parameters, String key)
    {
        if (parameters == null)
            return "";
        ByteBuffer value = parameters.get(key);
        if (value == null)
            return "";
        ByteBuffer duplicate = value.duplicate();
        byte[] bytes = new byte[duplicate.remaining()];
        duplicate.get(bytes);
        return new String(bytes, StandardCharsets.UTF_8);
    }

    private static String env(String key, String defaultValue)
    {
        String value = System.getenv(key);
        return value == null || value.length() == 0 ? defaultValue : value;
    }

    private static boolean boolEnv(String key, boolean defaultValue)
    {
        String value = env(key, defaultValue ? "1" : "0").toLowerCase();
        return value.equals("1") || value.equals("true") || value.equals("yes") || value.equals("on");
    }

    private static long longEnv(String key, long defaultValue)
    {
        try
        {
            return Long.parseLong(env(key, Long.toString(defaultValue)));
        }
        catch (NumberFormatException e)
        {
            return defaultValue;
        }
    }

    private static long parseLong(String value, long defaultValue)
    {
        try
        {
            return Long.parseLong(value);
        }
        catch (NumberFormatException e)
        {
            return defaultValue;
        }
    }

    private static boolean shouldTrace(long traceId)
    {
        if (traceId < SAMPLE_START_OP)
            return false;
        if (SAMPLE_LIMIT <= 0)
            return true;
        return traceId < SAMPLE_START_OP + SAMPLE_LIMIT;
    }

    private static String host(InetAddress address)
    {
        return address == null ? "" : address.getHostAddress();
    }

    private static String safe(Object value)
    {
        return value == null ? "" : value.toString();
    }

    private static String clean(Object value)
    {
        return safe(value).replace('\t', ' ').replace('\n', ' ').replace('\r', ' ');
    }

    private static String sanitize(String value)
    {
        String cleaned = safe(value).replaceAll("[^A-Za-z0-9_.-]", "_");
        return cleaned.length() == 0 ? "unknown" : cleaned;
    }

    private static String join(List<String> values, String separator)
    {
        StringBuilder builder = new StringBuilder();
        for (String value : values)
        {
            if (builder.length() > 0)
                builder.append(separator);
            builder.append(value);
        }
        return builder.toString();
    }
}
'''.strip() + "\n"


def replace_once(text: str, old: str, new: str, marker: str, file_label: str) -> str:
    if marker in text:
        return text
    if old not in text:
        raise SystemExit(f"missing patch anchor {marker!r} in {file_label}")
    return text.replace(old, new, 1)


def replace_all(text: str, old: str, new: str, marker: str, file_label: str) -> str:
    if marker in text:
        return text
    count = text.count(old)
    if count == 0:
        raise SystemExit(f"missing patch anchor {marker!r} in {file_label}")
    return text.replace(old, new)


def patch_storage_proxy(path: pathlib.Path) -> None:
    text = path.read_text(encoding="utf-8")
    text = replace_once(
        text,
        """        AbstractWriteResponseHandler<IMutation> responseHandler = rs.getWriteResponseHandler(naturalEndpoints, pendingEndpoints, consistency_level, callback, writeType, queryStartNanoTime);\n\n        // exit early if we can't fulfill the CL at this time\n""",
        """        AbstractWriteResponseHandler<IMutation> responseHandler = rs.getWriteResponseHandler(naturalEndpoints, pendingEndpoints, consistency_level, callback, writeType, queryStartNanoTime);\n        // NOFDB latency breakdown begin: create trace context\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.TraceContext nofdbTrace = org.apache.cassandra.utils.NoFDBLatencyBreakdown.createMutationTrace(mutation,\n                                                                                                                                                 FBUtilities.getBroadcastAddress(),\n                                                                                                                                                 naturalEndpoints,\n                                                                                                                                                 pendingEndpoints,\n                                                                                                                                                 consistency_level);\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.registerHandler(responseHandler, nofdbTrace);\n        // NOFDB latency breakdown end: create trace context\n\n        // exit early if we can't fulfill the CL at this time\n""",
        "NOFDB latency breakdown begin: create trace context",
        str(path),
    )
    text = replace_once(
        text,
        """    {\n        int targetsSize = Iterables.size(targets);\n""",
        """    {\n        // NOFDB latency breakdown begin: fanout trace\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.TraceContext nofdbTrace = org.apache.cassandra.utils.NoFDBLatencyBreakdown.traceForMutation(mutation);\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.logPoint(nofdbTrace,\n                                                                  \"coordinator\",\n                                                                  \"coordinator\",\n                                                                  \"coordinator_fanout_start\",\n                                                                  FBUtilities.getBroadcastAddress(),\n                                                                  \"ok\",\n                                                                  \"\");\n        // NOFDB latency breakdown end: fanout trace\n        int targetsSize = Iterables.size(targets);\n""",
        "NOFDB latency breakdown begin: fanout trace",
        str(path),
    )
    text = replace_once(
        text,
        """                        message = mutation.createMessage();\n""",
        """                        message = org.apache.cassandra.utils.NoFDBLatencyBreakdown.attachTrace(mutation.createMessage(), nofdbTrace);\n""",
        "attachTrace(mutation.createMessage(), nofdbTrace)",
        str(path),
    )
    text = replace_once(
        text,
        """        if (insertLocal)\n            performLocally(stage, Optional.of(mutation), mutation::apply, responseHandler);\n""",
        """        if (insertLocal)\n        {\n            // NOFDB latency breakdown begin: local branch start\n            org.apache.cassandra.utils.NoFDBLatencyBreakdown.logLocalBranchStart(nofdbTrace, FBUtilities.getBroadcastAddress());\n            // NOFDB latency breakdown end: local branch start\n            performLocally(stage, Optional.of(mutation), mutation::apply, responseHandler);\n        }\n""",
        "NOFDB latency breakdown begin: local branch start",
        str(path),
    )
    text = replace_once(
        text,
        """            for (InetAddress destination : localDc)\n                MessagingService.instance().sendRR(message, destination, responseHandler, true);\n""",
        """            for (InetAddress destination : localDc)\n            {\n                long nofdbRemoteSendStartNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                int nofdbCallbackId = MessagingService.instance().sendRR(message, destination, responseHandler, true);\n                long nofdbRemoteSendEndNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                org.apache.cassandra.utils.NoFDBLatencyBreakdown.logRemoteSend(nofdbTrace, destination, nofdbCallbackId, nofdbRemoteSendStartNs, nofdbRemoteSendEndNs);\n            }\n""",
        "logRemoteSend(nofdbTrace, destination",
        str(path),
    )
    path.write_text(text, encoding="utf-8")


def patch_storage_proxy_read(path: pathlib.Path) -> None:
    text = path.read_text(encoding="utf-8")
    text = replace_once(
        text,
        """                ReadResponse response;\n                try (ReadExecutionController executionController = command.executionController();\n                     UnfilteredPartitionIterator iterator = command.executeLocally(executionController))\n                {\n                    response = command.createResponse(iterator);\n                }\n""",
        """                ReadResponse response;\n                // NOFDB latency breakdown begin: local read KV engine span\n                org.apache.cassandra.utils.NoFDBLatencyBreakdown.TraceContext nofdbReadTrace = org.apache.cassandra.utils.NoFDBLatencyBreakdown.traceForReadCommand(command);\n                long nofdbReadKvStartNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                try (ReadExecutionController executionController = command.executionController();\n                     UnfilteredPartitionIterator iterator = command.executeLocally(executionController))\n                {\n                    response = command.createResponse(iterator);\n                }\n                long nofdbReadKvEndNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                org.apache.cassandra.utils.NoFDBLatencyBreakdown.logReadKvEngine(nofdbReadTrace,\n                                                                                  FBUtilities.getBroadcastAddress(),\n                                                                                  command.isDigestQuery(),\n                                                                                  nofdbReadKvStartNs,\n                                                                                  nofdbReadKvEndNs,\n                                                                                  \"local\");\n                // NOFDB latency breakdown end: local read KV engine span\n""",
        "NOFDB latency breakdown begin: local read KV engine span",
        str(path),
    )
    path.write_text(text, encoding="utf-8")


def patch_abstract_read_executor(path: pathlib.Path) -> None:
    text = path.read_text(encoding="utf-8")
    marker = "NOFDB latency breakdown begin: read trace context"
    if marker not in text:
        anchor = "        this.traceState = Tracing.instance.get();"
        idx = text.find(anchor)
        if idx < 0:
            raise SystemExit(f"missing patch anchor {marker!r} in {path}")
        line_end = text.find("\n", idx)
        if line_end < 0:
            raise SystemExit(f"missing patch anchor {marker!r} in {path}")
        insert = """\n        // NOFDB latency breakdown begin: read trace context\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.TraceContext nofdbReadTrace = org.apache.cassandra.utils.NoFDBLatencyBreakdown.createReadTrace(command,\n                                                                                                                                                   targetReplicas,\n                                                                                                                                                   consistencyLevel);\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.registerHandler(this.handler, nofdbReadTrace);\n        // NOFDB latency breakdown end: read trace context"""
        text = text[:line_end] + insert + text[line_end:]
    text = replace_once(
        text,
        """    private void makeRequests(ReadCommand readCommand, Iterable<InetAddress> endpoints)\n    {\n        boolean hasLocalEndpoint = false;\n""",
        """    private void makeRequests(ReadCommand readCommand, Iterable<InetAddress> endpoints)\n    {\n        // NOFDB latency breakdown begin: read request propagation\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.TraceContext nofdbReadTrace = org.apache.cassandra.utils.NoFDBLatencyBreakdown.traceForReadCommand(command);\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.attachReadCommand(readCommand, nofdbReadTrace);\n        // NOFDB latency breakdown end: read request propagation\n        boolean hasLocalEndpoint = false;\n""",
        "NOFDB latency breakdown begin: read request propagation",
        str(path),
    )
    text = replace_once(
        text,
        """            MessageOut<ReadCommand> message = readCommand.createMessage(MessagingService.instance().getVersion(endpoint));\n            MessagingService.instance().sendRRWithFailure(message, endpoint, handler);\n""",
        """            long nofdbReadSendStartNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n            MessageOut<ReadCommand> message = org.apache.cassandra.utils.NoFDBLatencyBreakdown.attachTrace(readCommand.createMessage(MessagingService.instance().getVersion(endpoint)),\n                                                                                                           nofdbReadTrace);\n            MessagingService.instance().sendRRWithFailure(message, endpoint, handler);\n            long nofdbReadSendEndNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n            org.apache.cassandra.utils.NoFDBLatencyBreakdown.logReadRemoteSend(nofdbReadTrace,\n                                                                                endpoint,\n                                                                                readCommand.isDigestQuery(),\n                                                                                nofdbReadSendStartNs,\n                                                                                nofdbReadSendEndNs);\n""",
        "logReadRemoteSend(nofdbReadTrace",
        str(path),
    )
    text = replace_once(
        text,
        """            logger.trace("reading {} locally", readCommand.isDigestQuery() ? "digest" : "data");\n            StageManager.getStage(Stage.READ).maybeExecuteImmediately(new LocalReadRunnable(command, handler));\n""",
        """            logger.trace("reading {} locally", readCommand.isDigestQuery() ? "digest" : "data");\n            org.apache.cassandra.utils.NoFDBLatencyBreakdown.logReadLocalEnqueue(nofdbReadTrace,\n                                                                                 org.apache.cassandra.utils.FBUtilities.getBroadcastAddress(),\n                                                                                 readCommand.isDigestQuery());\n            StageManager.getStage(Stage.READ).maybeExecuteImmediately(new LocalReadRunnable(command, handler));\n""",
        "logReadLocalEnqueue(nofdbReadTrace",
        str(path),
    )
    text = replace_once(
        text,
        """                MessagingService.instance().sendRRWithFailure(retryCommand.createMessage(version), extraReplica, handler);\n                speculated = true;\n""",
        """                // NOFDB latency breakdown begin: speculative read trace\n                org.apache.cassandra.utils.NoFDBLatencyBreakdown.TraceContext nofdbReadTrace = org.apache.cassandra.utils.NoFDBLatencyBreakdown.traceForReadCommand(command);\n                org.apache.cassandra.utils.NoFDBLatencyBreakdown.attachReadCommand(retryCommand, nofdbReadTrace);\n                long nofdbReadSendStartNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                MessageOut<ReadCommand> nofdbRetryMessage = org.apache.cassandra.utils.NoFDBLatencyBreakdown.attachTrace(retryCommand.createMessage(version),\n                                                                                                                          nofdbReadTrace);\n                MessagingService.instance().sendRRWithFailure(nofdbRetryMessage, extraReplica, handler);\n                long nofdbReadSendEndNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                org.apache.cassandra.utils.NoFDBLatencyBreakdown.logReadRemoteSend(nofdbReadTrace,\n                                                                                    extraReplica,\n                                                                                    retryCommand.isDigestQuery(),\n                                                                                    nofdbReadSendStartNs,\n                                                                                    nofdbReadSendEndNs);\n                // NOFDB latency breakdown end: speculative read trace\n                speculated = true;\n""",
        "NOFDB latency breakdown begin: speculative read trace",
        str(path),
    )
    path.write_text(text, encoding="utf-8")


def patch_mutation_verb_handler(path: pathlib.Path) -> None:
    text = path.read_text(encoding="utf-8")
    text = replace_once(
        text,
        """        try\n        {\n""",
        """        // NOFDB latency breakdown begin: remote trace context\n        final org.apache.cassandra.utils.NoFDBLatencyBreakdown.TraceContext nofdbTrace = org.apache.cassandra.utils.NoFDBLatencyBreakdown.traceFromMessage(message);\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.attachMutation(message.payload, nofdbTrace);\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.logPoint(nofdbTrace,\n                                                                  \"replica\",\n                                                                  \"\",\n                                                                  \"remote_mutation_received\",\n                                                                  org.apache.cassandra.utils.FBUtilities.getBroadcastAddress(),\n                                                                  \"ok\",\n                                                                  \"from=\" + message.from);\n        // NOFDB latency breakdown end: remote trace context\n\n        try\n        {\n""",
        "NOFDB latency breakdown begin: remote trace context",
        str(path),
    )
    text = replace_once(
        text,
        """                message.payload.applyFuture().thenAccept(o -> reply(id, replyTo)).exceptionally(wto -> {\n                    failed();\n                    return null;\n                });\n""",
        """                {\n                    final long nofdbApplyFutureStartNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                    message.payload.applyFuture().thenAccept(o -> {\n                        long nofdbApplyFutureEndNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                        org.apache.cassandra.utils.NoFDBLatencyBreakdown.logSpan(nofdbTrace,\n                                                                                  \"replica\",\n                                                                                  \"\",\n                                                                                  \"remote_apply_future\",\n                                                                                  nofdbApplyFutureStartNs,\n                                                                                  nofdbApplyFutureEndNs,\n                                                                                  org.apache.cassandra.utils.FBUtilities.getBroadcastAddress(),\n                                                                                  \"ok\",\n                                                                                  \"\");\n                        long nofdbReplyStartNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                        reply(id, replyTo);\n                        long nofdbReplyEndNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                        org.apache.cassandra.utils.NoFDBLatencyBreakdown.logSpan(nofdbTrace,\n                                                                                  \"replica\",\n                                                                                  \"\",\n                                                                                  \"remote_reply_send\",\n                                                                                  nofdbReplyStartNs,\n                                                                                  nofdbReplyEndNs,\n                                                                                  org.apache.cassandra.utils.FBUtilities.getBroadcastAddress(),\n                                                                                  \"ok\",\n                                                                                  \"reply_to=\" + replyTo);\n                    }).exceptionally(wto -> {\n                        failed();\n                        return null;\n                    });\n                }\n""",
        "remote_apply_future",
        str(path),
    )
    path.write_text(text, encoding="utf-8")


def patch_read_command_verb_handler(path: pathlib.Path) -> None:
    text = path.read_text(encoding="utf-8")
    text = replace_once(
        text,
        """        ReadCommand command = message.payload;\n        command.setMonitoringTime(message.constructionTime, message.isCrossNode(), message.getTimeout(), message.getSlowQueryTimeout());\n\n        ReadResponse response;\n""",
        """        ReadCommand command = message.payload;\n        // NOFDB latency breakdown begin: remote read trace context\n        final org.apache.cassandra.utils.NoFDBLatencyBreakdown.TraceContext nofdbReadTrace = org.apache.cassandra.utils.NoFDBLatencyBreakdown.traceFromReadMessage(message);\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.attachReadCommand(command, nofdbReadTrace);\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.logReadRemoteReceive(nofdbReadTrace,\n                                                                               message.from,\n                                                                               command.isDigestQuery());\n        // NOFDB latency breakdown end: remote read trace context\n        command.setMonitoringTime(message.constructionTime, message.isCrossNode(), message.getTimeout(), message.getSlowQueryTimeout());\n\n        ReadResponse response;\n""",
        "NOFDB latency breakdown begin: remote read trace context",
        str(path),
    )
    text = replace_once(
        text,
        """        ReadResponse response;\n        try (ReadExecutionController executionController = command.executionController();\n             UnfilteredPartitionIterator iterator = command.executeLocally(executionController))\n        {\n            response = command.createResponse(iterator);\n        }\n""",
        """        ReadResponse response;\n        // NOFDB latency breakdown begin: remote read KV engine span\n        long nofdbReadKvStartNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n        try (ReadExecutionController executionController = command.executionController();\n             UnfilteredPartitionIterator iterator = command.executeLocally(executionController))\n        {\n            response = command.createResponse(iterator);\n        }\n        long nofdbReadKvEndNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.logReadKvEngine(nofdbReadTrace,\n                                                                          org.apache.cassandra.utils.FBUtilities.getBroadcastAddress(),\n                                                                          command.isDigestQuery(),\n                                                                          nofdbReadKvStartNs,\n                                                                          nofdbReadKvEndNs,\n                                                                          \"remote\");\n        // NOFDB latency breakdown end: remote read KV engine span\n""",
        "NOFDB latency breakdown begin: remote read KV engine span",
        str(path),
    )
    text = replace_once(
        text,
        """        MessageOut<ReadResponse> reply = new MessageOut<>(MessagingService.Verb.REQUEST_RESPONSE, response, serializer());\n        MessagingService.instance().sendReply(reply, id, message.from);\n""",
        """        MessageOut<ReadResponse> reply = new MessageOut<>(MessagingService.Verb.REQUEST_RESPONSE, response, serializer());\n        // NOFDB latency breakdown begin: remote read reply send\n        long nofdbReadReplyStartNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n        MessagingService.instance().sendReply(reply, id, message.from);\n        long nofdbReadReplyEndNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.logReadRemoteReplySend(nofdbReadTrace,\n                                                                                 message.from,\n                                                                                 command.isDigestQuery(),\n                                                                                 nofdbReadReplyStartNs,\n                                                                                 nofdbReadReplyEndNs);\n        // NOFDB latency breakdown end: remote read reply send\n""",
        "NOFDB latency breakdown begin: remote read reply send",
        str(path),
    )
    path.write_text(text, encoding="utf-8")


def patch_read_callback(path: pathlib.Path) -> None:
    text = path.read_text(encoding="utf-8")
    text = replace_once(
        text,
        """    public void response(MessageIn<ReadResponse> message)\n    {\n        resolver.preprocess(message);\n""",
        """    public void response(MessageIn<ReadResponse> message)\n    {\n        // NOFDB latency breakdown begin: read response receive\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.logReadResponseReceived(this, message == null ? null : message.from);\n        // NOFDB latency breakdown end: read response receive\n        resolver.preprocess(message);\n""",
        "NOFDB latency breakdown begin: read response receive",
        str(path),
    )
    path.write_text(text, encoding="utf-8")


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


def patch_write_response_handler(path: pathlib.Path) -> None:
    text = path.read_text(encoding="utf-8")
    text = replace_once(
        text,
        """    public void response(MessageIn<T> m)\n    {\n        if (responsesUpdater.decrementAndGet(this) == 0)\n            signal();\n    }\n""",
        """    public void response(MessageIn<T> m)\n    {\n        // NOFDB latency breakdown begin: handler response\n        org.apache.cassandra.utils.NoFDBLatencyBreakdown.logHandlerResponse(this, m == null ? null : m.from);\n        // NOFDB latency breakdown end: handler response\n        if (responsesUpdater.decrementAndGet(this) == 0)\n        {\n            org.apache.cassandra.utils.NoFDBLatencyBreakdown.logHandlerComplete(this);\n            signal();\n        }\n    }\n""",
        "NOFDB latency breakdown begin: handler response",
        str(path),
    )
    path.write_text(text, encoding="utf-8")


def patch_keyspace(path: pathlib.Path) -> None:
    text = path.read_text(encoding="utf-8")
    text = replace_all(
        text,
        """                commitLogPosition = CommitLog.instance.add(mutation);\n""",
        """                // NOFDB latency breakdown begin: commitlog span\n                long nofdbCommitLogStartNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                commitLogPosition = CommitLog.instance.add(mutation);\n                long nofdbCommitLogEndNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                org.apache.cassandra.utils.NoFDBLatencyBreakdown.logMutationSpan(mutation,\n                                                                                  \"replica_commitlog\",\n                                                                                  nofdbCommitLogStartNs,\n                                                                                  nofdbCommitLogEndNs,\n                                                                                  \"\");\n                // NOFDB latency breakdown end: commitlog span\n""",
        "NOFDB latency breakdown begin: commitlog span",
        str(path),
    )
    text = replace_all(
        text,
        """                cfs.apply(upd, indexTransaction, opGroup, commitLogPosition);\n""",
        """                // NOFDB latency breakdown begin: memtable span\n                long nofdbMemtableStartNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                cfs.apply(upd, indexTransaction, opGroup, commitLogPosition);\n                long nofdbMemtableEndNs = org.apache.cassandra.utils.NoFDBLatencyBreakdown.nowNs();\n                org.apache.cassandra.utils.NoFDBLatencyBreakdown.logMutationSpan(mutation,\n                                                                                  \"replica_memtable\",\n                                                                                  nofdbMemtableStartNs,\n                                                                                  nofdbMemtableEndNs,\n                                                                                  cfs.name);\n                // NOFDB latency breakdown end: memtable span\n""",
        "NOFDB latency breakdown begin: memtable span",
        str(path),
    )
    path.write_text(text, encoding="utf-8")


def patch_execute_message(path: pathlib.Path) -> None:
    text = path.read_text(encoding="utf-8")
    text = replace_once(
        text,
        """            // Some custom QueryHandlers are interested by the bound names. We provide them this information\n            // by wrapping the QueryOptions.\n""",
        """            // NOFDB latency breakdown begin: CQL execute frontend trace\n            org.apache.cassandra.utils.NoFDBLatencyBreakdown.beginCqlRequest(getCustomPayload(), \"execute\", queryStartNanoTime);\n            // NOFDB latency breakdown end: CQL execute frontend trace\n\n            // Some custom QueryHandlers are interested by the bound names. We provide them this information\n            // by wrapping the QueryOptions.\n""",
        "NOFDB latency breakdown begin: CQL execute frontend trace",
        str(path),
    )
    text = replace_once(
        text,
        """            Message.Response response = handler.processPrepared(statement, state, queryOptions, getCustomPayload(), queryStartNanoTime);\n            if (options.skipMetadata() && response instanceof ResultMessage.Rows)\n""",
        """            Message.Response response = handler.processPrepared(statement, state, queryOptions, getCustomPayload(), queryStartNanoTime);\n            org.apache.cassandra.utils.NoFDBLatencyBreakdown.endCqlRequest(\"ok\", \"\");\n            if (options.skipMetadata() && response instanceof ResultMessage.Rows)\n""",
        "endCqlRequest(\"ok\"",
        str(path),
    )
    text = replace_once(
        text,
        """        catch (Exception e)\n        {\n            JVMStabilityInspector.inspectThrowable(e);\n""",
        """        catch (Exception e)\n        {\n            org.apache.cassandra.utils.NoFDBLatencyBreakdown.endCqlRequest(\"error\", e.getClass().getName());\n            JVMStabilityInspector.inspectThrowable(e);\n""",
        "endCqlRequest(\"error\"",
        str(path),
    )
    text = replace_once(
        text,
        """        finally\n        {\n            Tracing.instance.stopSession();\n        }\n""",
        """        finally\n        {\n            org.apache.cassandra.utils.NoFDBLatencyBreakdown.clearCqlRequest();\n            Tracing.instance.stopSession();\n        }\n""",
        "clearCqlRequest()",
        str(path),
    )
    path.write_text(text, encoding="utf-8")


def patch_query_message(path: pathlib.Path) -> None:
    text = path.read_text(encoding="utf-8")
    text = replace_once(
        text,
        """            Message.Response response = ClientState.getCQLQueryHandler().process(query, state, options, getCustomPayload(), queryStartNanoTime);\n            if (options.skipMetadata() && response instanceof ResultMessage.Rows)\n""",
        """            // NOFDB latency breakdown begin: CQL query frontend trace\n            org.apache.cassandra.utils.NoFDBLatencyBreakdown.beginCqlRequest(getCustomPayload(), \"query\", queryStartNanoTime);\n            Message.Response response = ClientState.getCQLQueryHandler().process(query, state, options, getCustomPayload(), queryStartNanoTime);\n            org.apache.cassandra.utils.NoFDBLatencyBreakdown.endCqlRequest(\"ok\", \"\");\n            // NOFDB latency breakdown end: CQL query frontend trace\n            if (options.skipMetadata() && response instanceof ResultMessage.Rows)\n""",
        "NOFDB latency breakdown begin: CQL query frontend trace",
        str(path),
    )
    text = replace_once(
        text,
        """        catch (Exception e)\n        {\n            JVMStabilityInspector.inspectThrowable(e);\n""",
        """        catch (Exception e)\n        {\n            org.apache.cassandra.utils.NoFDBLatencyBreakdown.endCqlRequest(\"error\", e.getClass().getName());\n            JVMStabilityInspector.inspectThrowable(e);\n""",
        "endCqlRequest(\"error\"",
        str(path),
    )
    text = replace_once(
        text,
        """        finally\n        {\n            Tracing.instance.stopSession();\n        }\n""",
        """        finally\n        {\n            org.apache.cassandra.utils.NoFDBLatencyBreakdown.clearCqlRequest();\n            Tracing.instance.stopSession();\n        }\n""",
        "clearCqlRequest()",
        str(path),
    )
    path.write_text(text, encoding="utf-8")


def patch_maven_urls(root: pathlib.Path) -> None:
    paths = [
        root / "build.xml",
        root / "build.properties",
        root / "build.properties.default",
    ]
    replacements = {
        "http://repo2.maven.org/maven2": "https://repo.maven.apache.org/maven2",
        "https://repo2.maven.org/maven2": "https://repo.maven.apache.org/maven2",
        "http://repo1.maven.org/maven2": "https://repo.maven.apache.org/maven2",
        "https://repo1.maven.org/maven2": "https://repo.maven.apache.org/maven2",
    }
    for path in paths:
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8")
        for old, new in replacements.items():
            text = text.replace(old, new)
        path.write_text(text, encoding="utf-8")


def patch_build_xml(path: pathlib.Path) -> None:
    text = path.read_text(encoding="utf-8")
    replacements = {
        "http://repo2.maven.org/maven2/org/apache/maven/maven-ant-tasks": (
            "https://repo.maven.apache.org/maven2/org/apache/maven/maven-ant-tasks"
        ),
        "https://repo1.maven.org/maven2/org/apache/maven/maven-ant-tasks": (
            "https://repo.maven.apache.org/maven2/org/apache/maven/maven-ant-tasks"
        ),
    }
    for old, new in replacements.items():
        text = text.replace(old, new)
    path.write_text(text, encoding="utf-8")


def patch_tree(root: pathlib.Path) -> None:
    java_root = root / "src" / "java" / "org" / "apache" / "cassandra"
    if not java_root.exists():
        raise SystemExit(f"not a Cassandra-family source tree: {root}")

    patch_maven_urls(root)
    patch_build_xml(root / "build.xml")

    helper_path = java_root / "utils" / "NoFDBLatencyBreakdown.java"
    helper_path.parent.mkdir(parents=True, exist_ok=True)
    helper_path.write_text(HELPER_SOURCE, encoding="utf-8")

    patch_storage_proxy(java_root / "service" / "StorageProxy.java")
    patch_storage_proxy_read(java_root / "service" / "StorageProxy.java")
    patch_abstract_read_executor(java_root / "service" / "AbstractReadExecutor.java")
    patch_mutation_verb_handler(java_root / "db" / "MutationVerbHandler.java")
    patch_read_command_verb_handler(java_root / "db" / "ReadCommandVerbHandler.java")
    patch_write_response_handler(java_root / "service" / "WriteResponseHandler.java")
    patch_read_callback(java_root / "service" / "ReadCallback.java")
    patch_channel_proxy(java_root / "io" / "util" / "ChannelProxy.java")
    patch_keyspace(java_root / "db" / "Keyspace.java")
    patch_execute_message(java_root / "transport" / "messages" / "ExecuteMessage.java")
    patch_query_message(java_root / "transport" / "messages" / "QueryMessage.java")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True, type=pathlib.Path)
    parser.add_argument("--baseline", choices=["cassandra", "depart"], required=True)
    args = parser.parse_args()

    patch_tree(args.root)
    print(f"patched {args.baseline} deploy tree: {args.root}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
