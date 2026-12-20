import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var session: SessionStore
    @State private var email = ""
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "leaf.circle.fill")
                            .font(.system(size: 56))
                            .foregroundStyle(.green)
                        Text("EUDR Lâm Đồng")
                            .font(.title2.weight(.bold))
                        Text("Cơ sở dữ liệu vùng trồng cà phê tuân thủ EUDR")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .listRowBackground(Color.clear)
                }

                Section("Đăng nhập") {
                    TextField("Email", text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.emailAddress)
                    SecureField("Mật khẩu", text: $password)
                        .textContentType(.password)
                }

                if let error = session.errorMessage {
                    Section {
                        ErrorBanner(message: error)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }

                Section {
                    Button {
                        Task {
                            await session.login(
                                email: email.trimmingCharacters(in: .whitespaces),
                                password: password
                            )
                        }
                    } label: {
                        if session.isBusy {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text("Đăng nhập").frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(session.isBusy || email.isEmpty || password.isEmpty)
                }

                Section {
                    Text("Dùng tài khoản khảo sát viên của hệ thống eudr.lamdong.gov.vn. "
                         + "Thông tin đăng nhập chỉ lưu trong Keychain trên máy này để tự đăng nhập lại khi phiên hết hạn.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Đăng nhập")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
