import AppKit
import SwiftUI

@MainActor
struct ControlsView: View {
    private enum Target {
        case system, codex
    }

    @ObservedObject var settings: TrailSettings
    @Environment(\.colorScheme) private var appearance
    @State private var target: Target = .system

    private var accent: Color {
        appearance == .dark
            ? Color(red: 0.35, green: 0.91, blue: 0.65)
            : Color(red: 0.035, green: 0.43, blue: 0.29)
    }

    var body: some View {
        let isSystem = target == .system
        let profile = isSystem ? $settings.system : $settings.codex
        let selected = profile.wrappedValue

        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 10) {
                if let icon = NSImage(named: "AppIcon") {
                    Image(nsImage: icon).resizable().frame(width: 43, height: 43)
                        .accessibilityHidden(true)
                }
                Text("鼠标拖尾").font(.system(size: 23, weight: .semibold))
                Spacer()
                Toggle("启用拖尾", isOn: profile.enabled)
                    .toggleStyle(.switch)
                    .accessibilityLabel(isSystem ? "系统鼠标拖尾" : "Codex 小鼠标拖尾")
                    .accessibilityIdentifier(isSystem ? "trail.enabled" : "trail.codex")
            }

            Picker("设置对象", selection: $target) {
                Text("系统鼠标").tag(Target.system)
                Text("Codex 小鼠标").tag(Target.codex)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.large)
            .accessibilityIdentifier("trail.target")

            TrailPreview(mode: selected.mode, lifetime: selected.length.seconds,
                         enabled: selected.enabled, shape: isSystem ? .arrow : .codex, scale: CGFloat(selected.scale),
                         spacing: selected.spacing, distanceDensity: selected.distanceDensity)
                .frame(height: 140)

            VStack(alignment: .leading, spacing: 8) {
                Text("着色模式").font(.system(size: 13, weight: .semibold))
                HStack(spacing: 9) {
                    modeOption(.classic, selection: profile.mode,
                               title: "经典渐变", description: "每道残影随时间由绿变紫")
                    modeOption(.sequence, selection: profile.mode,
                               title: "起步渐变", description: "绿、蓝、紫循环，停下后重置")
                }
            }

            VStack(spacing: 0) {
                settingsRow(title: "残影间距") {
                    Picker("残影间距", selection: profile.spacing) {
                        Text("线性等距").tag(TrailSpacing.distance)
                        Text("非线性").tag(TrailSpacing.adaptive)
                    }
                    .accessibilityHint("线性沿路径保持固定间距，非线性兼顾距离和时间")
                    .accessibilityIdentifier("trail.spacing")
                    .help("线性等距按路径距离摆放残影。非线性兼顾移动距离和时间。")
                }
                Divider().padding(.horizontal, 12)
                settingsRow(title: "线性密度") {
                    percentSlider("线性密度", value: profile.distanceDensity,
                                  range: TrailSpacing.densityRange, identifier: "trail.density", resetLabel: "恢复默认密度")
                        .disabled(selected.spacing != .distance)
                        .help("在线性等距模式下调整。100% 对应每 \(Int(TrailSpacing.referenceStep)) 个屏幕点一道，百分比越高越密。")
                }
                Divider().padding(.horizontal, 12)
                settingsRow(title: "残影大小") {
                    percentSlider("残影大小", value: profile.scale, range: 0.5...2,
                                  identifier: "trail.scale", resetLabel: "恢复默认大小")
                }
                Divider().padding(.horizontal, 12)
                settingsRow(title: "拖尾长度") {
                    Picker("拖尾长度", selection: profile.length) {
                        ForEach(TrailLength.allCases, id: \.self) { length in
                            Text(length.title).tag(length)
                        }
                    }
                    .accessibilityIdentifier("trail.length")
                }
                if isSystem {
                    Divider().padding(.horizontal, 12)
                    settingsRow(title: "系统残影形状") {
                        Picker("系统残影形状", selection: $settings.followsTextCursor) {
                            Text("跟随文本光标").tag(true)
                            Text("固定箭头").tag(false)
                        }
                        .accessibilityIdentifier("trail.shape")
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.10)))
            .frame(minHeight: 204, alignment: .top)

            HStack {
                Text("从 Dock 可随时重新打开此窗口。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("退出应用") { NSApp.terminate(nil) }
                    .controlSize(.small)
                    .accessibilityIdentifier("app.quit")
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(width: 550)
        .fixedSize(horizontal: false, vertical: true)
        .tint(accent)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func percentSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                               identifier: String, resetLabel: String) -> some View {
        let percent = Int((value.wrappedValue * 100).rounded())
        return HStack(spacing: 7) {
            Slider(value: value, in: range, step: 0.05) { Text(title) }
                .accessibilityValue("\(percent)%")
                .accessibilityIdentifier(identifier)
            Text("\(percent)%")
                .font(.system(size: 12).monospacedDigit())
                .frame(width: 39, alignment: .trailing)
                .accessibilityHidden(true)
            Button { value.wrappedValue = 1 } label: {
                Image(systemName: "arrow.counterclockwise")
            }
            .buttonStyle(.plain)
            .disabled(percent == 100)
            .help("恢复到 100%")
            .accessibilityLabel(resetLabel)
            .accessibilityIdentifier(identifier + ".reset")
        }
    }

    private func modeOption(_ mode: TrailMode, selection: Binding<TrailMode>,
                            title: String, description: String) -> some View {
        let selected = selection.wrappedValue == mode
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button {
            selection.wrappedValue = mode
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary)
                    Text(description).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(selected ? accent : Color.secondary.opacity(0.58))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background(shape.fill(selected ? accent.opacity(0.09) : Color.primary.opacity(0.025)))
            .overlay(shape.strokeBorder(selected ? accent.opacity(0.77) : Color.primary.opacity(0.13), lineWidth: selected ? 1.4 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(description)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("mode." + mode.rawValue)
    }

    private func settingsRow<Control: View>(title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .medium))
                .accessibilityHidden(true)
            Spacer()
            control()
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 204)
        }
        .frame(height: 40)
        .padding(.horizontal, 13)
    }
}

@MainActor
final class ControlsWindowController: NSWindowController {
    init(settings: TrailSettings) {
        let view = NSHostingView(rootView: ControlsView(settings: settings))
        let size = view.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "斯安威斯坦"
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentView = view
        window.center()
        window.setFrameAutosaveName("SandevistanControls")
        window.setContentSize(size)
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
