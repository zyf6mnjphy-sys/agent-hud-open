import SwiftUI

struct PopoverView: View {
    @ObservedObject var store: EngineStore
    let onOpenStats: () -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(spacing: 10) {
                    if let err = store.lastError {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            Spacer()
                        }
                        .padding(8)
                        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }

                    if let idx = store.snapshot?.indexing, idx.kind != nil && !idx.complete && idx.pending > 0 {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("正在索引本地日志（剩余 \(idx.pending) 个文件）…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(8)
                        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }

                    if store.groupedQuotas.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "gauge.with.dots.needle.33percent")
                                .font(.system(size: 28))
                                .foregroundStyle(.secondary)
                            Text("暂无额度数据")
                                .font(.headline)
                            Text(store.engineStatus)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                    } else {
                        ForEach(store.groupedQuotas) { group in
                            ProviderQuotaCard(group: group, showRemaining: store.showRemaining)
                        }
                    }

                    if let totals = store.snapshot?.totals {
                        totalsBanner(totals)
                    }
                }
                .padding(12)
            }
            .frame(maxHeight: 460)

            Divider()
            footerBar
        }
        .frame(width: 380)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(HUDIdentity.name)
                    .font(.system(size: 13, weight: .semibold))
                Text(store.snapshot?.generatedAt != nil
                     ? "更新于 \(Formatters.relativeTime(store.snapshot?.generatedAt))"
                     : store.engineStatus)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                store.showRemaining.toggle()
                store.setSetting(key: "quotaDisplay", value: store.showRemaining ? "remaining" : "consumed")
            } label: {
                Text(store.showRemaining ? "剩余" : "已用")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("切换显示已用或剩余额度")

            Button {
                store.refreshNow()
            } label: {
                if store.isRefreshing {
                    ProgressView().controlSize(.mini).frame(width: 14, height: 14)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.isRefreshing)
            .help("立即刷新全部额度")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func totalsBanner(_ totals: TokenTotals) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("近期累计 Token")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(Formatters.formatTokens(totals.total))
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
            }
            Spacer()
            if let usd = totals.usd {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("按官方 API 估算")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(Formatters.formatUSD(usd))
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                }
            }
        }
        .padding(10)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Toggle(isOn: $store.hudVisible) {
                Text("悬浮条")
                    .font(.system(size: 11.5))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            Spacer()

            Button {
                onOpenStats()
            } label: {
                Label("统计", systemImage: "chart.bar.xaxis")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                onOpenSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("设置")

            Button {
                MacUpdater.shared.check()
            } label: {
                Image(systemName: "arrow.down.circle")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("检查更新…")
            .accessibilityLabel("检查更新…")

            Button {
                onQuit()
            } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("退出")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct ProviderQuotaCard: View {
    let group: EngineStore.ProviderQuotaGroup
    let showRemaining: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(ProviderStyle.accentColor(for: group.vendor))
                    .frame(width: 8, height: 8)
                Text(group.displayName)
                    .font(.system(size: 13, weight: .semibold))
                if let plan = group.planLabel, !plan.isEmpty {
                    Text(plan)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(ProviderStyle.accentColor(for: group.vendor).opacity(0.16), in: Capsule())
                        .foregroundStyle(ProviderStyle.accentColor(for: group.vendor))
                }
                if group.stale {
                    Text("已过期")
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                        .foregroundStyle(.orange)
                }
                Spacer()
                if let acc = group.accountLabel, !acc.isEmpty {
                    Text(acc)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 140, alignment: .trailing)
                }
            }

            if let warn = group.warning, !warn.isEmpty {
                Text(warn)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }

            ForEach(group.quotas) { q in
                QuotaRowView(quota: q, showRemaining: showRemaining)
            }
        }
        .padding(10)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
        )
    }
}

private struct QuotaRowView: View {
    let quota: QuotaItem
    let showRemaining: Bool

    var body: some View {
        let pct = showRemaining ? quota.remainingPercent : quota.clampedUsedPercent
        let barColor = ProviderStyle.quotaBarColor(usedPercent: quota.clampedUsedPercent, status: quota.status)
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(quota.displayLabel)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer()
                Text("重置 \(Formatters.resetCountdown(quota.resetAt))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text(String(format: "%.0f%%", pct))
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(quota.isStale ? .secondary : barColor)
                    .frame(width: 38, alignment: .trailing)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(2, geo.size.width * CGFloat(pct / 100.0)))
                }
            }
            .frame(height: 5)
        }
    }
}
