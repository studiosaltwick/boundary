import BoundaryCore
import Charts
import SwiftUI

let brandGreen = Color(red: 0.20, green: 0.42, blue: 0.40)

struct InsightsTab: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let r = model.insights
        Group {
            VStack(alignment: .leading, spacing: 16) {
                if r.trackedDays == 0 {
                    Text("No activity yet. Insights appear once the enforcer is running.")
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 12) {
                        StatCard(value: "\(r.currentStreak)", unit: r.currentStreak == 1 ? "day" : "days",
                                 label: "Current streak", symbol: "flame.fill", tint: .orange)
                        StatCard(value: "\(r.bestStreak)", unit: r.bestStreak == 1 ? "day" : "days",
                                 label: "Best streak", symbol: "trophy.fill", tint: .yellow)
                        StatCard(value: "\(r.slipsThisWeek)", unit: r.slipsThisWeek == 1 ? "slip" : "slips",
                                 label: "Last 7 days", symbol: "exclamationmark.circle.fill", tint: .red)
                        StatCard(value: "\(r.winsThisWeek)", unit: r.winsThisWeek == 1 ? "win" : "wins",
                                 label: "Last 7 days", symbol: "hand.thumbsup.fill", tint: brandGreen)
                    }

                    TrendBanner(insights: r)

                    Card(title: "Focus, last 7 days") {
                        if r.focusSessions == 0 && r.focusMinutes == 0 {
                            Text("No focus sessions yet. Start one from the menu bar.").foregroundStyle(.secondary)
                        } else {
                            HStack(spacing: 24) {
                                FocusStat(value: focusTime(r.focusMinutes), label: "focused")
                                FocusStat(value: "\(r.focusCompleted)", label: "completed")
                                FocusStat(value: "\(r.focusEndedEarly)", label: "ended early")
                                FocusStat(value: "\(r.focusDistractions)", label: "distractions blocked")
                            }
                            if let top = r.topDistractions.first {
                                Text("Most tempting: \(top.name) (\(top.count)×)").font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }

                    Card(title: "Slips, last 14 days") {
                        Chart(r.daily, id: \.day) { d in
                            BarMark(x: .value("Day", d.day, unit: .day), y: .value("Slips", d.slips))
                                .foregroundStyle(d.slips == 0 ? brandGreen.opacity(0.35) : Color.red.opacity(0.8))
                                .cornerRadius(3)
                        }
                        .chartXAxis { AxisMarks(values: .stride(by: .day, count: 2)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
                        .frame(height: 120)
                        .overlay {
                            if r.daily.allSatisfy({ $0.slips == 0 }) {
                                Label("No slips in the last 14 days", systemImage: "checkmark.seal.fill")
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(brandGreen)
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(.background, in: Capsule())
                            }
                        }
                    }

                    HStack(alignment: .top, spacing: 12) {
                        Card(title: "Most tempting, 30 days") {
                            VStack(alignment: .leading, spacing: 6) {
                                if r.topApps.isEmpty { Text("Nothing tempting yet").foregroundStyle(.secondary) }
                                ForEach(r.topApps.prefix(5), id: \.app) { a in
                                    HStack { Text(a.app); Spacer(); Text("\(a.count)").monospacedDigit().foregroundStyle(.secondary) }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Card(title: "Recent") {
                            VStack(alignment: .leading, spacing: 6) {
                                if r.recent.isEmpty { Text("No activity yet").foregroundStyle(.secondary) }
                                ForEach(Array(r.recent.prefix(8).enumerated()), id: \.offset) { _, e in
                                    HStack(spacing: 8) {
                                        Image(systemName: e.isSlip ? "xmark.circle.fill" : e.isWin ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(e.isSlip ? Color.red : e.isWin ? brandGreen : Color.secondary)
                                        Text(e.summary).lineLimit(1)
                                        Spacer()
                                        Text(e.at, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}

func focusTime(_ m: Int) -> String { m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m" }

struct FocusStat: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(.purple)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// matches the grouped Form look
struct Card<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }
}

struct StatCard: View {
    let value: String
    let unit: String
    let label: String
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).foregroundStyle(tint)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                Text(unit).foregroundStyle(.secondary)
            }
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }
}

struct TrendBanner: View {
    let insights: Insights

    var body: some View {
        let (symbol, color, title, text) = content
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.title2).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }

    private var content: (String, Color, String, String) {
        let r = insights
        let compare = "\(r.slipsThisWeek) slip\(r.slipsThisWeek == 1 ? "" : "s") this week vs \(r.slipsLastWeek) the week before."
        switch r.trend {
        case .new:
            return ("sparkles", .blue, "Getting started", "Trends appear after your first full week. \(r.trackedDays) day\(r.trackedDays == 1 ? "" : "s") tracked so far.")
        case .improving:
            return ("arrow.down.right.circle.fill", brandGreen, "Improving", compare)
        case .steady:
            return r.slipsThisWeek == 0
                ? ("checkmark.seal.fill", brandGreen, "Holding strong", "No slips for two weeks running.")
                : ("equal.circle.fill", .gray, "Steady", compare)
        case .slipping:
            return ("arrow.up.right.circle.fill", .red, "Slipping", compare)
        }
    }
}
