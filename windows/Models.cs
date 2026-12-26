using System.Collections.Generic;

// RPC response models matching swift-ui/Sources/Models.swift.
internal sealed class SnapshotResponse
{
    public bool? unchanged { get; set; }
    public int? schemaVersion { get; set; }
    public string generatedAt { get; set; }
    public int? statisticsRevision { get; set; }
    public IndexingStatus indexing { get; set; }
    public string mode { get; set; }
    public TokenTotals totals { get; set; }
    public QuotaItem[] quotas { get; set; }
    public AccountItem[] accounts { get; set; }
    public SessionItem[] sessions { get; set; }
    public ProviderItem[] providers { get; set; }
    public ClientItem[] clients { get; set; }
    public AppSettingsModel settings { get; set; }
    public BillingItem[] billing { get; set; }

    public SnapshotResponse()
    {
        quotas = new QuotaItem[0];
        accounts = new AccountItem[0];
        sessions = new SessionItem[0];
        providers = new ProviderItem[0];
        clients = new ClientItem[0];
        billing = new BillingItem[0];
    }
}

internal sealed class ClientItem
{
    public string id { get; set; }
    public string agent { get; set; }
    public bool enabled { get; set; }
}

internal sealed class IndexingStatus
{
    public bool complete { get; set; }
    public int pending { get; set; }
    public string kind { get; set; }
    public long? bytesDone { get; set; }
    public long? bytesTotal { get; set; }
}

internal sealed class TokenTotals
{
    public long input { get; set; }
    public long output { get; set; }
    public long cacheRead { get; set; }
    public long cacheWrite { get; set; }
    public long reasoning { get; set; }
    public long total { get; set; }
    public double? usd { get; set; }
    public double? cny { get; set; }
}

internal sealed class QuotaItem
{
    public string id { get; set; }
    public string source { get; set; }
    public string accountId { get; set; }
    public string vendor { get; set; }
    public string name { get; set; }
    public string shortLabel { get; set; }
    public bool? allModels { get; set; }
    // Rust serializes real account durations as floats (e.g. 604800.0).
    public double? windowDurationSeconds { get; set; }
    public double? usedPercent { get; set; }
    public string resetAt { get; set; }
    public string status { get; set; }
    public string account { get; set; }
    public string observedAt { get; set; }
    public QuotaMetrics metrics { get; set; }
}

internal sealed class QuotaMetrics
{
    public double? burnRatePctPerHour { get; set; }
    public double? tokensPerHour { get; set; }
    public QuotaOutlook outlook { get; set; }
    public QuotaBudget budget { get; set; }
}

internal sealed class QuotaOutlook
{
    public string kind { get; set; }
    public double? ratePctPerHour { get; set; }
    public string exhaustsAt { get; set; }
    public bool? beforeReset { get; set; }
    public double? projectedUsedPercent { get; set; }
}

internal sealed class QuotaBudget
{
    public double expectedUsedPercent { get; set; }
    public double paceDelta { get; set; }
    public string status { get; set; }
}

internal sealed class AccountItem
{
    public string id { get; set; }
    public string provider { get; set; }
    public string label { get; set; }
    public string plan { get; set; }
    public string planLabel { get; set; }
    public string name { get; set; }
    public string checkedAt { get; set; }
    public bool stale { get; set; }
    public string warning { get; set; }
    public string notice { get; set; }
    public bool? current { get; set; }
    public ResetCredits resetCredits { get; set; }
}

internal sealed class ResetCredits
{
    public int availableCount { get; set; }
    public ResetCreditItem[] credits { get; set; }

    public ResetCredits()
    {
        credits = new ResetCreditItem[0];
    }
}

internal sealed class ResetCreditItem
{
    public string id { get; set; }
    public string expiresAt { get; set; }
}

internal sealed class ProviderItem
{
    public string id { get; set; }
    public string name { get; set; }
    public bool detected { get; set; }
    public bool enabled { get; set; }
    public string notice { get; set; }
    public int sessions { get; set; }
    public ProviderRecent recent { get; set; }
    public ProviderAccountStatus accountStatus { get; set; }
}

internal sealed class ProviderRecent
{
    public long tokens { get; set; }
    public Dictionary<string, double> costs { get; set; }
    public long unpricedTokens { get; set; }

    public ProviderRecent()
    {
        costs = new Dictionary<string, double>();
    }
}

internal sealed class ProviderAccountStatus
{
    public string status { get; set; }
    public string checkedAt { get; set; }
    public string notice { get; set; }
    public string failure { get; set; }
}

internal sealed class SessionItem
{
    public string id { get; set; }
    public string provider { get; set; }
    public string source { get; set; }
    public string title { get; set; }
    public string state { get; set; }
    public string model { get; set; }
    public string updatedAt { get; set; }
}

internal sealed class BillingItem
{
    public string id { get; set; }
    public string vendor { get; set; }
    public string label { get; set; }
    public double amount { get; set; }
    public string currency { get; set; }
    public string level { get; set; }
}

internal sealed class AppSettingsModel
{
    public bool? hudVisible { get; set; }
    public string quotaDisplay { get; set; }
    public bool? launchAtLogin { get; set; }
    public bool? showMenuBarIcon { get; set; }
    public bool? liveStatus { get; set; }
    public string appearance { get; set; }
}

internal sealed class StatisticsResponse
{
    public string kind { get; set; }
    public int? dataRevision { get; set; }
    public string generatedAt { get; set; }
    public int? metadataSessionCount { get; set; }
    public int? sessionCount { get; set; }
    public StatisticsTotal totals { get; set; }
    public StatisticsBucket[] buckets { get; set; }
    public StatisticsProvider[] providers { get; set; }
    public StatisticsModel[] models { get; set; }
    public StatisticsAvailable available { get; set; }
    public StatisticsCoverage coverage { get; set; }
    public StatisticsPeriod[] recent { get; set; }
    public StatisticsHeatmap heatmap { get; set; }

    public StatisticsResponse()
    {
        buckets = new StatisticsBucket[0];
        providers = new StatisticsProvider[0];
        models = new StatisticsModel[0];
        recent = new StatisticsPeriod[0];
    }
}

internal sealed class StatisticsPeriod
{
    public string id { get; set; }
    public string from { get; set; }
    public string to { get; set; }
    public StatisticsTotal totals { get; set; }
    public StatisticsModel[] models { get; set; }

    public StatisticsPeriod()
    {
        models = new StatisticsModel[0];
    }
}

internal sealed class StatisticsHeatmap
{
    public string from { get; set; }
    public string to { get; set; }
    public long[][] tokens { get; set; }
    public double[][] intensity { get; set; }

    public StatisticsHeatmap()
    {
        tokens = new long[0][];
        intensity = new double[0][];
    }
}

internal sealed class StatisticsTokens
{
    public long cacheWrite { get; set; }
    public long input { get; set; }
    public long reasoning { get; set; }
    public long output { get; set; }
    public long cacheRead { get; set; }
}

internal sealed class StatisticsCost
{
    public Dictionary<string, double> amounts { get; set; }
    public long pricedTokens { get; set; }
    public long unpricedTokens { get; set; }

    public StatisticsCost()
    {
        amounts = new Dictionary<string, double>();
    }
}

internal sealed class StatisticsTotal
{
    public StatisticsTokens tokens { get; set; }
    public long selectedTokens { get; set; }
    public StatisticsCost cost { get; set; }
}

internal sealed class StatisticsBucket
{
    public string timestamp { get; set; }
    public long selectedTokens { get; set; }
    public int? sessions { get; set; }
    public double? costUSD { get; set; }
}

internal sealed class StatisticsProvider
{
    public string id { get; set; }
    public string name { get; set; }
    public long selectedTokens { get; set; }
    public StatisticsTokens tokens { get; set; }
    public StatisticsCost cost { get; set; }
    public double? cacheReadShare { get; set; }
    public int? sessionCount { get; set; }
    public long[] series { get; set; }
    public StatisticsModel[] models { get; set; }

    public StatisticsProvider()
    {
        series = new long[0];
        models = new StatisticsModel[0];
    }
}

internal sealed class StatisticsModel
{
    public string id { get; set; }
    public string provider { get; set; }
    public string name { get; set; }
    public long selectedTokens { get; set; }
    public StatisticsTokens tokens { get; set; }
    public StatisticsCost cost { get; set; }
}

internal sealed class StatisticsAvailable
{
    public StatisticsNamedId[] providers { get; set; }

    public StatisticsAvailable()
    {
        providers = new StatisticsNamedId[0];
    }
}

internal sealed class StatisticsNamedId
{
    public string id { get; set; }
    public string name { get; set; }
}

internal sealed class StatisticsCoverage
{
    public string state { get; set; }
    public string notice { get; set; }
    public bool? dailyAggregates { get; set; }
}

internal sealed class QuotaHistoryResponse
{
    public string kind { get; set; }
    public string generatedAt { get; set; }
    public string from { get; set; }
    public string to { get; set; }
    public QuotaHistoryWindow[] windows { get; set; }

    public QuotaHistoryResponse()
    {
        windows = new QuotaHistoryWindow[0];
    }
}

internal sealed class QuotaHistoryWindow
{
    public string id { get; set; }
    public string vendor { get; set; }
    public string name { get; set; }
    public string shortLabel { get; set; }
    public double? windowDurationSeconds { get; set; }
    public string resetAt { get; set; }
    public double[][][] segments { get; set; }
    public double[] resets { get; set; }

    public QuotaHistoryWindow()
    {
        segments = new double[0][][];
        resets = new double[0];
    }
}
