import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pal) private var pal
    var onAddLink: () -> Void

    var body: some View {
        ZStack {
            GlassBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(spacing: 12) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(pal.text)
                                .frame(width: 44, height: 44)
                                .tileGlass(22)
                        }
                        .buttonStyle(GlassPress())
                        Text("الإعدادات").font(.title(24)).foregroundStyle(pal.text).tracking(1.5)
                        Spacer()
                    }

                    section("وضع الألوان") {
                        HStack(spacing: 8) {
                            ForEach(AppearanceMode.allCases, id: \.rawValue) { m in
                                choice(m.title, selected: store.appearance == m) { store.appearance = m }
                            }
                        }
                    }

                    section("الثيم") {
                        HStack(spacing: 8) {
                            ForEach(ThemeStyle.allCases, id: \.rawValue) { t in
                                choice(t.title, selected: store.theme == t) { store.theme = t }
                            }
                        }
                    }

                    VStack(spacing: 10) {
                        toggleRow("الاهتزازات", $store.haptics)
                        toggleRow("إضاءة محيطية حول الفيديو", $store.ambient)
                        toggleRow("نافذة مصغّرة تلقائياً (PiP)", $store.pipAuto)
                    }

                    Button {
                        onAddLink()
                    } label: {
                        HStack {
                            Text("إضافة رابط M3U").font(.app(15)).foregroundStyle(pal.text)
                            Spacer()
                            Image(systemName: "chevron.left").foregroundStyle(pal.textDim)
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 56)
                        .tileGlass(20)
                    }
                    .buttonStyle(GlassPress())
                }
                .padding(16)
            }
        }
        .presentationDetents([.large])
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.app(13)).foregroundStyle(pal.textDim).padding(.horizontal, 4)
            content()
        }
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            Text(title)
                .font(.app(14))
                .foregroundStyle(pal.text)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .tileGlass(18, tint: selected ? pal.chipHi : nil)
        }
        .buttonStyle(GlassPress())
    }

    private func toggleRow(_ title: String, _ isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title).font(.app(15)).foregroundStyle(pal.text)
            Spacer()
            Toggle("", isOn: isOn).labelsHidden()
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .tileGlass(20)
    }
}
