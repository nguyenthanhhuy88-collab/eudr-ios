import SwiftUI

struct StatusBadge: View {
    var status: StatusObject?

    var body: some View {
        Text(status?.label ?? "—")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background((status?.swiftUIColor ?? .gray).opacity(0.18))
            .foregroundStyle(status?.swiftUIColor ?? .gray)
            .clipShape(Capsule())
    }
}

struct ErrorBanner: View {
    var message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.red.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct LoadingRow: View {
    var text: String = "Đang tải…"
    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 12)
    }
}

/// Numeric text field bound to an optional Double (comma or dot decimals).
struct DecimalField: View {
    var title: String
    @Binding var value: Double?

    @State private var text: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 140)
                .focused($focused)
                .onChange(of: text) { _, newValue in
                    let normalized = newValue.replacingOccurrences(of: ",", with: ".")
                    value = Double(normalized)
                }
        }
        .onAppear { syncText() }
        .onChange(of: value) { _, _ in
            if !focused { syncText() }
        }
    }

    private func syncText() {
        if let value {
            text = value == value.rounded()
                ? String(format: "%.0f", value)
                : String(format: "%g", value)
        } else {
            text = ""
        }
    }
}

/// Numeric text field bound to an optional Int.
struct IntField: View {
    var title: String
    @Binding var value: Int?

    @State private var text: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", text: $text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 140)
                .focused($focused)
                .onChange(of: text) { _, newValue in
                    value = Int(newValue.filter(\.isNumber))
                }
        }
        .onAppear { text = value.map(String.init) ?? "" }
        .onChange(of: value) { _, newValue in
            if !focused { text = newValue.map(String.init) ?? "" }
        }
    }
}

struct InfoRow: View {
    var label: String
    var value: String

    var body: some View {
        HStack(alignment: .top) {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}
