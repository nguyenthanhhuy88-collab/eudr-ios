import SwiftUI

/// Step 5: confirm summary (GET /api/garden/show), history log
/// (GET /api/garden/log/list) and submit for approval
/// (POST /api/garden/request-approval).
struct ConfirmView: View {
    var gardenId: Int
    var lotCode: String

    @State private var garden: Garden?
    @State private var plants: [GardenPlant] = []
    @State private var logs: [GardenLog] = []
    @State private var isLoading = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var showSubmitConfirm = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let errorMessage {
                ErrorBanner(message: errorMessage)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if let infoMessage {
                Label(infoMessage, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            if isLoading && garden == nil {
                LoadingRow(text: "Đang tải thông tin xác nhận…")
            }

            if let garden {
                Section("Thông tin vườn") {
                    InfoRow(label: "Mã lô", value: lotCode)
                    InfoRow(label: "Mã vườn", value: garden.code ?? "#\(garden.id)")
                    InfoRow(label: "Trạng thái", value: garden.status?.value ?? "—")
                    InfoRow(label: "Xã", value: garden.commune ?? "—")
                    InfoRow(label: "Thôn/Buôn", value: garden.village ?? "—")
                    InfoRow(label: "Người sở hữu",
                            value: garden.owner?.name ?? garden.ownerId?.value.map { "#\($0)" } ?? "—")
                    InfoRow(label: "Người canh tác",
                            value: garden.farmer?.name ?? garden.farmerId?.value.map { "#\($0)" } ?? "—")
                    InfoRow(label: "Pháp lý đất", value: legalLabel(garden.landLegalStatus))
                    InfoRow(label: "Loại đất", value: garden.landType ?? "—")
                    InfoRow(label: "Tổng diện tích", value: Fmt.ha(garden.totalArea?.value))
                    InfoRow(label: "Cây lâu năm", value: Fmt.ha(garden.perennialCropLandArea?.value))
                    InfoRow(label: "Cây hàng năm", value: Fmt.ha(garden.annualCropArea?.value))
                    if let lat = garden.lat?.value, let lon = garden.lon?.value {
                        InfoRow(label: "Tâm vườn",
                                value: String(format: "%.6f, %.6f", lat, lon))
                    }
                }
            }

            Section("Cây trồng") {
                if plants.isEmpty {
                    Text("Chưa khai cây trồng nào.").foregroundStyle(.secondary)
                } else {
                    ForEach(plants) { plant in
                        HStack {
                            Text(PlantType.name(for: plant.plantId?.value))
                            Spacer()
                            Text("\(plant.totalPlant?.value ?? 0) cây · \(Fmt.ha(plant.purePlantingArea?.value))")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                Button {
                    showSubmitConfirm = true
                } label: {
                    if isSubmitting {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Label("Gửi duyệt", systemImage: "paperplane.fill")
                            .frame(maxWidth: .infinity)
                    }
                }
                .disabled(isSubmitting || garden == nil)
            } footer: {
                Text("Sau khi gửi duyệt, hồ sơ chuyển sang trạng thái \"Chờ duyệt\" để cấp trên phê duyệt.")
            }

            Section("Lịch sử cập nhật") {
                if logs.isEmpty {
                    Text("Chưa có lịch sử.").foregroundStyle(.secondary)
                } else {
                    ForEach(logs) { log in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(log.descriptions ?? "Cập nhật")
                            Text(Fmt.dateTime(log.createdAt))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .navigationTitle("Xác nhận — \(lotCode)")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .confirmationDialog(
            "Gửi duyệt hồ sơ lô \(lotCode)?",
            isPresented: $showSubmitConfirm,
            titleVisibility: .visible
        ) {
            Button("Gửi duyệt") { Task { await submit() } }
            Button("Hủy", role: .cancel) {}
        } message: {
            Text("Kiểm tra kỹ ranh giới, chủ vườn, diện tích và cây trồng trước khi gửi.")
        }
    }

    private func legalLabel(_ value: String?) -> String {
        switch value {
        case "certified": return "Có giấy chứng nhận QSDĐ"
        case "extract_pending": return "Có trích lục địa chính (đang chờ cấp)"
        case "not_certified": return "Chưa có sổ"
        default: return value ?? "—"
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            garden = try await APIClient.shared.get(
                "/api/garden/show", query: ["id": "\(gardenId)"]
            )
        } catch {
            errorMessage = error.localizedDescription
        }
        if let result: [GardenPlant] = try? await APIClient.shared.get(
            "/api/garden/plant/list", query: ["garden_id": "\(gardenId)"]
        ) {
            plants = result
        }
        if let page: Paginator<GardenLog> = try? await APIClient.shared.getPage(
            "/api/garden/log/list",
            query: ["garden_id": "\(gardenId)", "paginate": "1", "page": "1", "per_page": "30"]
        ) {
            logs = page.data
        }
    }

    private func submit() async {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            let message = try await APIClient.shared.sendIgnoringData(
                method: "POST",
                path: "/api/garden/request-approval",
                body: ["id": gardenId]
            )
            infoMessage = message ?? "Đã gửi duyệt hồ sơ lô \(lotCode)."
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
