import SwiftUI
import Charts

struct DashboardView: View {
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var includeLegacy = false
    @State private var data: DashboardData?
    @State private var notificationCount: Int?
    @State private var isLoading = false
    @State private var errorMessage: String?

    init() {
        let cal = Calendar(identifier: .gregorian)
        let today = cal.startOfDay(for: Date())
        _endDate = State(initialValue: today)
        _startDate = State(initialValue: cal.date(byAdding: .day, value: -6, to: today) ?? today)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    filterCard
                    if let errorMessage {
                        VStack(spacing: 8) {
                            ErrorBanner(message: errorMessage)
                            Button {
                                Task { await load() }
                            } label: {
                                Label("Thử tải lại", systemImage: "arrow.clockwise")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(isLoading)
                            if data != nil {
                                Text("Đang hiển thị số liệu tải lần trước.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if isLoading && data == nil {
                        LoadingRow()
                    }
                    if let totals = data?.totals {
                        totalsGrid(totals)
                    }
                    if let chart = data?.chart, !chart.labels.isEmpty {
                        chartCard(chart)
                    }
                }
                .padding()
            }
            .navigationTitle("Tiến độ khảo sát")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "bell.fill")
                        if let count = notificationCount, count > 0 {
                            Text("\(count)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(3)
                                .background(Color.red)
                                .clipShape(Circle())
                                .offset(x: 8, y: -8)
                        }
                    }
                }
            }
            .refreshable { await load() }
            .task { await load() }
        }
    }

    private var filterCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            DatePicker("Từ ngày", selection: $startDate, in: ...endDate,
                       displayedComponents: .date)
            DatePicker("Đến ngày", selection: $endDate, in: startDate...,
                       displayedComponents: .date)
            Toggle("Tính thêm dữ liệu đồng bộ cũ", isOn: $includeLegacy)
            Button {
                Task { await load() }
            } label: {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Label("Áp dụng", systemImage: "line.3.horizontal.decrease.circle")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isLoading)
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func totalsGrid(_ totals: DashboardTotals) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tiến độ chung").font(.headline)
            HStack(spacing: 12) {
                bigCard(title: "Tổng số lô theo dõi",
                        value: "\(totals.total?.value ?? 0)",
                        color: .primary)
                bigCard(title: "Tỉ lệ đã duyệt",
                        value: String(format: "%.0f%%", totals.acceptedPercentage?.value ?? 0),
                        color: .green)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                statCard(title: "Hoàn thành", value: totals.accepted?.value, color: .green)
                statCard(title: "Đang khảo sát", value: totals.pending?.value, color: .teal)
                statCard(title: "Chờ duyệt", value: totals.pendingApproval?.value, color: .orange)
                statCard(title: "Từ chối", value: totals.rejected?.value, color: .red)
                statCard(title: "Chưa khảo sát", value: totals.notStarted?.value, color: .gray)
                if includeLegacy {
                    statCard(title: "Đồng bộ cũ", value: totals.legacy?.value, color: .purple)
                }
            }
        }
    }

    private func bigCard(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(color)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func statCard(title: String, value: Int?, color: Color) -> some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Text("\(value ?? 0)").font(.title3.weight(.bold))
            }
            Spacer()
        }
        .padding(12)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func chartCard(_ chart: DashboardChart) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Lô được duyệt theo ngày").font(.headline)
            Chart {
                ForEach(Array(zip(chart.labels, chart.data).enumerated()), id: \.offset) { _, pair in
                    BarMark(
                        x: .value("Ngày", pair.0),
                        y: .value("Số lô", pair.1.value ?? 0)
                    )
                    .foregroundStyle(Color.green.gradient)
                }
            }
            .frame(height: 200)
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "Asia/Saigon")
        fmt.dateFormat = "yyyy-MM-dd"

        // Notifications load in parallel — weak signal shouldn't serialize.
        async let notifications: NotificationSummary? = try? APIClient.shared.get(
            "/admin/application-notifications")
        do {
            let result: DashboardData = try await APIClient.shared.get(
                "/personal-task-details",
                query: [
                    "include_legacy": includeLegacy ? "1" : "0",
                    "start_date": fmt.string(from: startDate),
                    "end_date": fmt.string(from: endDate),
                ]
            )
            data = result
        } catch is CancellationError {
            // View went away; nothing to report.
        } catch {
            errorMessage = error.localizedDescription
        }
        if let summary = await notifications {
            notificationCount = summary.count?.value
        }
    }
}
