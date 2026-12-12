#include <jni.h>
#include <stdint.h>
#include <sys/time.h>
#include <time.h>

static jlong nofdb_clock_realtime_ns(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_REALTIME, &ts) == 0) {
    return (jlong)((uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec);
  }

  struct timeval tv;
  if (gettimeofday(&tv, NULL) == 0) {
    return (jlong)((uint64_t)tv.tv_sec * 1000000000ULL + (uint64_t)tv.tv_usec * 1000ULL);
  }

  return 0;
}

JNIEXPORT jlong JNICALL
Java_org_apache_cassandra_utils_NoFDBLatencyBreakdown_nofdbClockRealtimeNs(
    JNIEnv* env, jclass cls) {
  (void)env;
  (void)cls;
  return nofdb_clock_realtime_ns();
}

JNIEXPORT jlong JNICALL
Java_site_ycsb_db_CassandraCQLClient_nofdbClockRealtimeNs(
    JNIEnv* env, jclass cls) {
  (void)env;
  (void)cls;
  return nofdb_clock_realtime_ns();
}

JNIEXPORT jlong JNICALL
Java_site_ycsb_DBWrapper_nofdbClockRealtimeNs(JNIEnv* env, jclass cls) {
  (void)env;
  (void)cls;
  return nofdb_clock_realtime_ns();
}

JNIEXPORT jlong JNICALL
Java_site_ycsb_db_rocksdb_Replicator_nofdbClockRealtimeNs(
    JNIEnv* env, jclass cls) {
  (void)env;
  (void)cls;
  return nofdb_clock_realtime_ns();
}
