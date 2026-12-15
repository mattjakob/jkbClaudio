import SwiftUI

struct TokenStatsCard: View {
    let usage: TokenUsageSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Local tokens today").font(.headline)
                Spacer()
                Text(compactTokens(usage.todayTotal.total)).fontWeight(.semibold)
            }
            ForEach(modelShares, id: \.0) { model, percent in
                HStack {
                    Text(model).lineLimit(1)
                    Spacer()
                    Text("\(percent)%").monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private var modelShares: [(String, Int)] {
        let sorted = usage.today.sorted { $0.value.total > $1.value.total }
        let shares = percentageShares(sorted.map(\.value.total))
        return Array(zip(sorted.map(\.key), shares))
    }
}

struct AccountTokensCard: View {
    let tokens: AccountTokens

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Account tokens").font(.headline)
            HStack {
                metric("Today", tokens.today)
                metric("Peak day", tokens.peakDay)
                metric("Lifetime", tokens.lifetime)
            }
        }
        .card()
    }

    @ViewBuilder private func metric(_ name: String, _ count: Int?) -> some View {
        if let count {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.caption).foregroundStyle(.secondary)
                Text(compactTokens(count)).font(.body.monospacedDigit().weight(.medium))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
