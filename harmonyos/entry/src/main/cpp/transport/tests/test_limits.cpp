#include "../trans_core/limits.h"
#include "test_harness.h"

// 限额常量钉值（设计稿 §4.3 限额表＋协议域钉值单源核验；改动须同步设计稿）。

ATL_CASE(limits, connectionConcurrency) {
  ATL_CHECK_EQ(airlanetrans::kMaxConcurrentConnections, 64);
  ATL_CHECK_EQ(airlanetrans::kMaxActiveUploads, 8);
  ATL_CHECK_EQ(airlanetrans::kOutboundExchangePoolLimit, 4);
}

ATL_CASE(limits, bodyLimits) {
  ATL_CHECK_EQ(airlanetrans::kHttpBodyLimitBytes, 1073741824ull);
  ATL_CHECK_EQ(airlanetrans::kResponseBodyLimitBytes, 64ull * 1024 * 1024);
}

ATL_CASE(limits, bodyTextLimit_64k) {
  ATL_CHECK_EQ(airlanetrans::kRequestBodyTextLimitBytes, 64ull * 1024);
  ATL_CHECK_EQ(airlanetrans::kHeaderAreaLimitBytes, 64ull * 1024);
}

ATL_CASE(limits, stagingBuffer) {
  ATL_CHECK_EQ(airlanetrans::kStagingBlockBytes, size_t(512) * 1024);
  ATL_CHECK_EQ(airlanetrans::kStagingAggregationBlocks, 16);
  ATL_CHECK_EQ(airlanetrans::kStagingAggregationBlocksLowMemory, 8);
  ATL_CHECK_EQ(airlanetrans::kStagingMaxCollisionProbes, 10000);
}

ATL_CASE(limits, stallFailFast_15s) {
  ATL_CHECK_EQ(airlanetrans::kUploadStallFailFastMs, int64_t(15000));
}

ATL_CASE(limits, idleReclaim_300s_60sScan) {
  ATL_CHECK_EQ(airlanetrans::kSessionIdleTimeoutMs, int64_t(300000));
  ATL_CHECK_EQ(airlanetrans::kIdleReclaimScanIntervalMs, int64_t(60000));
}

ATL_CASE(limits, controlPlaneTimeouts_30s) {
  ATL_CHECK_EQ(airlanetrans::kControlHeaderTimeoutMs, int64_t(30000));
  ATL_CHECK_EQ(airlanetrans::kControlBodyChunkTimeoutMs, int64_t(30000));
}

ATL_CASE(limits, outboundTimeouts_8s_70s) {
  ATL_CHECK_EQ(airlanetrans::kConnectTimeoutMs, int64_t(8000));
  ATL_CHECK_EQ(airlanetrans::kPrepareResponseTimeoutMs, int64_t(70000));
}

ATL_CASE(limits, decisionTimeout_60s) {
  ATL_CHECK_EQ(airlanetrans::kDecisionTimeoutMs, int64_t(60000));
}

ATL_CASE(limits, keepalive_60_10_3) {
  ATL_CHECK_EQ(airlanetrans::kKeepaliveIdleSecs, 60);
  ATL_CHECK_EQ(airlanetrans::kKeepaliveIntervalSecs, 10);
  ATL_CHECK_EQ(airlanetrans::kKeepaliveCount, 3);
}

ATL_CASE(limits, eventQueueCapacities) {
  ATL_CHECK_EQ(airlanetrans::kEventQueueRequestLimit, size_t(256));
  ATL_CHECK_EQ(airlanetrans::kEventQueueProgressLimit, size_t(256));
  ATL_CHECK_EQ(airlanetrans::kEventQueueLogLimit, size_t(64));
}

ATL_CASE(limits, progressAndStreamParams) {
  ATL_CHECK_EQ(airlanetrans::kUploadProgressStepPercent, 5);
  ATL_CHECK_EQ(airlanetrans::kOutboundUploadChunkBytes, 1024ull * 1024);
  ATL_CHECK_EQ(airlanetrans::kBridgeFeedCreditChunks, 2);
}

ATL_CASE(limits, acceptBackoff_100ms_10s) {
  ATL_CHECK_EQ(airlanetrans::kAcceptResourceBackoffInitialMs, int64_t(100));
  ATL_CHECK_EQ(airlanetrans::kAcceptResourceBackoffMaxMs, int64_t(10000));
}
