import SwiftUI

struct RootTabView: View {
    @EnvironmentObject private var session: SessionStore
    @State private var showLogoutConfirm = false

    var body: some View {
        TabView {
            DashboardView()
                .tabItem { Label("Tiến độ", systemImage: "chart.bar.fill") }

            SurveyListView()
                .tabItem { Label("Khảo sát", systemImage: "map.fill") }

            ReviewView()
                .tabItem { Label("Duyệt kết quả", systemImage: "checkmark.seal.fill") }

            FarmersView()
                .tabItem { Label("Nông dân", systemImage: "person.2.fill") }

            profileTab
                .tabItem { Label("Tài khoản", systemImage: "person.crop.circle.fill") }
        }
    }

    private var profileTab: some View {
        NavigationStack {
            List {
                Section("Tài khoản") {
                    InfoRow(label: "Hệ thống", value: "eudr.lamdong.gov.vn")
                    if let creds = Keychain.load() {
                        InfoRow(label: "Email đăng nhập", value: creds.email)
                    }
                }
                Section {
                    NavigationLink {
                        OfflineDataView()
                    } label: {
                        Label("Dữ liệu offline", systemImage: "internaldrive.fill")
                    }
                } footer: {
                    Text("Đồng bộ thửa đất, nông hộ và bản đồ vệ tinh về máy để mở nhanh và dùng được khi mất sóng.")
                }
                Section {
                    Button(role: .destructive) {
                        showLogoutConfirm = true
                    } label: {
                        Label("Đăng xuất", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } footer: {
                    Text("Đăng xuất sẽ xóa phiên làm việc và thông tin đăng nhập đã lưu trên máy này.")
                }
            }
            .navigationTitle("Tài khoản")
            .confirmationDialog("Đăng xuất khỏi hệ thống?",
                                isPresented: $showLogoutConfirm,
                                titleVisibility: .visible) {
                Button("Đăng xuất", role: .destructive) { session.logout() }
                Button("Hủy", role: .cancel) {}
            }
        }
    }
}
