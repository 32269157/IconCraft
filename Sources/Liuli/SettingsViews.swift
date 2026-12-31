import AppKit
import SwiftUI

/// The Settings window's tabs. The window takes each tab's height, its bottom edge moving there from the last one's.
struct SettingsTabs: View {
    let store: Store
    @State private var height: CGFloat?

    var body: some View {
        TabView {
            GeneralSettingsView(store: store).modifier(SettingsPage(height: $height))
                .tabItem { Label("通用", systemImage: "gearshape") }
            ImportsSettingsView().modifier(SettingsPage(height: $height))
                .tabItem { Label("导入", systemImage: "tray.and.arrow.down") }
            AdvancedSettingsView(store: store).modifier(SettingsPage(height: $height))
                .tabItem { Label("高级", systemImage: "gearshape.2") }
        }
        .windowResizeAnchor(.top)
    }
}

/// A tab at its own height, in the window's (`height`), which follows it. SwiftUI alone changes the window's height at
/// once, and with the tab's selection animated the new tab slides in from the middle and the window first jumps the
/// wrong way.
private struct SettingsPage: ViewModifier {
    @Binding var height: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            // A grouped form is a scroll view: this one has nothing to scroll, but showed its scroller on the way.
            .scrollDisabled(true)
            .scrollIndicators(.never)
            .scrollEdgeEffectHidden(true, for: .all)
            .frame(width: 520)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { new in
                guard height != new else { return }
                withAnimation(height == nil || reduceMotion ? nil : .easeInOut(duration: 0.25)) { height = new }
            }
            .modifier(SettingsHeight(height: height))
    }
}

/// The window's height on its way: laid out anew at each step, so the tab stays at the top (an animated `frame` alone
/// moves the toolbar's background along), and in whole points: between two, the form's scroll view goes in and out from
/// under the toolbar, which flickers.
private struct SettingsHeight: ViewModifier, Animatable {
    var height: CGFloat?
    var animatableData: CGFloat {
        get { height ?? 0 }
        set { if height != nil { height = newValue } }
    }

    func body(content: Content) -> some View {
        content.transaction { $0.animation = nil }.frame(height: height?.rounded(.up), alignment: .top)
    }
}

/// Settings ▸ General: how the canvas and the exploded view show things (it never changes what is exported).
struct GeneralSettingsView: View {
    @ObservedObject var store: Store

    var body: some View {
        Form {
            Section {
                Toggle("背景随画布移动", isOn: $store.backdropFollowsCanvas)
                Picker("预览分辨率", selection: Binding(get: { store.previewResolution }, set: { store.setPreviewResolution($0) })) {
                    ForEach(PreviewResolution.choices, id: \.1) { Text($0.0).tag($0.1) }
                }
                Toggle("拖拽时降低分辨率", isOn: Binding(get: { store.reduceWhileDragging }, set: { store.setReduceWhileDragging($0) }))
            } header: {
                Text("画布")
            } footer: {
                Text("导出时始终按完整尺寸渲染。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle(isOn: Binding(get: { store.explodesEveryLayer }, set: { store.setExplodesEveryLayer($0) })) {
                    Text("显示不透明度为 0 的图层")
                    Text("仅在部分外观中显示的图层会留在原位，而不是滑入滑出。")
                }
                Toggle(isOn: Binding(get: { store.explodesEdgeLight }, set: { store.setExplodesEdgeLight($0) })) {
                    Text("在每个图层上显示边缘高光")
                    Text("关闭后仅背景拥有边缘高光，且可能被图稿遮挡。")
                }
                Toggle(isOn: Binding(get: { store.explodesGlassThrough }, set: { store.setExplodesGlassThrough($0) })) {
                    Text("透过玻璃显示玻璃")
                    Text("关闭后，玻璃会遮挡同一组中位于其后的玻璃。")
                }
                Toggle(isOn: Binding(get: { store.explodesHalfLight }, set: { store.setExplodesHalfLight($0) })) {
                    Text("转动光照时降低分辨率")
                    Text("图层较多的图标中高光移动更流畅，但光照停止前画面会较粗糙。")
                }
            } header: {
                Text("分解视图")
            }
        }
        .formStyle(.grouped)
    }
}

/// Settings ▸ Advanced: for looking into the renderer.
struct AdvancedSettingsView: View {
    @ObservedObject var store: Store

    var body: some View {
        Form {
            Section {
                Toggle("显示性能浮层", isOn: Binding(get: { store.showStats }, set: { store.setPerformanceOverlay($0) }))
            }
            Section {
                LabeledContent("渲染器") { Text(RendererInfo.text).textSelection(.enabled) }
            }
        }
        .formStyle(.grouped)
    }
}

/// A folder's path as Finder shows it (its icons and names, the middle shortened when long); clicking a part shows it
/// in Finder.
struct PathControl: NSViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSPathControl {
        let control = NSPathControl()
        control.pathStyle = .standard
        control.isEditable = false
        control.focusRingType = .none
        control.target = context.coordinator
        control.action = #selector(Coordinator.clicked(_:))
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.url = url
        return control
    }

    func updateNSView(_ control: NSPathControl, context: Context) {
        if control.url != url { control.url = url }
    }

    final class Coordinator: NSObject {
        @objc func clicked(_ sender: NSPathControl) {
            guard let url = sender.clickedPathItem?.url ?? sender.url else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
