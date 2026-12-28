#if os(iOS)
import SwiftUI
import UIKit

/// iOS 端原生 UIKit 上下文菜单动作定义。
struct NativeContextMenuAction {
    let title: String
    let systemImage: String?
    let isDestructive: Bool
    let handler: () -> Void

    init(
        title: String,
        systemImage: String? = nil,
        isDestructive: Bool = false,
        handler: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isDestructive = isDestructive
        self.handler = handler
    }
}

/// iOS 端原生 UIKit 上下文菜单项定义，支持单条操作、分组分隔线与子菜单。
enum NativeContextMenuItem {
    case action(NativeContextMenuAction)
    case submenu(title: String, systemImage: String? = nil, children: [NativeContextMenuItem])
    case section([NativeContextMenuItem])
}

/// 使用原生 UIKit 上下文菜单交互承接长按浮起与轻点手势，
/// 避免 SwiftUI 延迟列表或网格中重复长按时原位视图与浮起层隐藏不同步导致的叠影。
struct NativeContextMenuContainer<Content: View>: UIViewRepresentable {
    let cornerRadius: CGFloat
    let isCircular: Bool
    let previewBackgroundColor: UIColor
    let accessibilityLabel: String
    let onTap: (() -> Void)?
    let menuItems: [NativeContextMenuItem]
    @ViewBuilder let content: () -> Content

    init(
        cornerRadius: CGFloat,
        isCircular: Bool = false,
        previewBackgroundColor: UIColor = .clear,
        accessibilityLabel: String,
        onTap: (() -> Void)? = nil,
        menuItems: [NativeContextMenuItem],
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.isCircular = isCircular
        self.previewBackgroundColor = previewBackgroundColor
        self.accessibilityLabel = accessibilityLabel
        self.onTap = onTap
        self.menuItems = menuItems
        self.content = content
    }

    init(
        cornerRadius: CGFloat,
        isCircular: Bool = false,
        previewBackgroundColor: UIColor = .clear,
        accessibilityLabel: String,
        onTap: (() -> Void)? = nil,
        actions: [NativeContextMenuAction],
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            cornerRadius: cornerRadius,
            isCircular: isCircular,
            previewBackgroundColor: previewBackgroundColor,
            accessibilityLabel: accessibilityLabel,
            onTap: onTap,
            menuItems: actions.map(NativeContextMenuItem.action),
            content: content
        )
    }

    func makeUIView(context: Context) -> UIView {
        let containerView = UIView(frame: .zero)
        containerView.backgroundColor = .clear
        updateAccessibility(on: containerView)

        let hostingController = UIHostingController(
            rootView: HostedContent(
                colorScheme: context.environment.colorScheme,
                redactionReasons: context.environment.redactionReasons,
                content: content()
            )
        )
        hostingController.overrideUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
        hostingController.view.backgroundColor = .clear
        hostingController.safeAreaRegions = []
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false

        containerView.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.topAnchor.constraint(equalTo: containerView.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            hostingController.view.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)
        ])

        let tapGesture = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap)
        )
        tapGesture.isEnabled = onTap != nil
        containerView.addGestureRecognizer(tapGesture)

        let contextMenuInteraction = UIContextMenuInteraction(delegate: context.coordinator)
        containerView.addInteraction(contextMenuInteraction)

        context.coordinator.hostingController = hostingController
        context.coordinator.interactionView = containerView
        context.coordinator.tapGesture = tapGesture

        return containerView
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.hostingController?.overrideUserInterfaceStyle =
            context.environment.colorScheme == .dark ? .dark : .light
        context.coordinator.hostingController?.rootView = HostedContent(
            colorScheme: context.environment.colorScheme,
            redactionReasons: context.environment.redactionReasons,
            content: content()
        )
        context.coordinator.tapGesture?.isEnabled = onTap != nil
        updateAccessibility(on: uiView)
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        for interaction in uiView.interactions where interaction is UIContextMenuInteraction {
            uiView.removeInteraction(interaction)
        }
        if let tapGesture = coordinator.tapGesture {
            uiView.removeGestureRecognizer(tapGesture)
            coordinator.tapGesture = nil
        }
        coordinator.hostingController?.view.removeFromSuperview()
        coordinator.hostingController = nil
        coordinator.interactionView = nil
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: UIView,
        context: Context
    ) -> CGSize? {
        if let width = proposal.width, let height = proposal.height {
            return CGSize(width: width, height: height)
        }
        guard let hostingController = context.coordinator.hostingController else {
            return nil
        }

        let targetSize = CGSize(
            width: proposal.width ?? UIView.layoutFittingExpandedSize.width,
            height: proposal.height ?? UIView.layoutFittingExpandedSize.height
        )
        let fittedSize = hostingController.sizeThatFits(in: targetSize)
        return CGSize(
            width: proposal.width ?? fittedSize.width,
            height: proposal.height ?? fittedSize.height
        )
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    private func updateAccessibility(on view: UIView) {
        if onTap != nil {
            view.isAccessibilityElement = true
            view.accessibilityTraits = .button
            view.accessibilityLabel = accessibilityLabel
        } else {
            view.isAccessibilityElement = false
            view.accessibilityTraits = []
            view.accessibilityLabel = nil
        }
    }

    fileprivate struct HostedContent: View {
        let colorScheme: ColorScheme
        let redactionReasons: RedactionReasons
        let content: Content

        var body: some View {
            content
                .environment(\.colorScheme, colorScheme)
                .redacted(reason: redactionReasons)
        }
    }

    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        var parent: NativeContextMenuContainer
        fileprivate var hostingController: UIHostingController<HostedContent>?
        weak var interactionView: UIView?
        weak var tapGesture: UITapGestureRecognizer?

        init(parent: NativeContextMenuContainer) {
            self.parent = parent
        }

        @objc func handleTap() {
            parent.onTap?()
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            let elements = parent.menuItems.compactMap(Self.makeMenuElement)
            guard !elements.isEmpty else { return nil }

            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                UIMenu(title: "", children: elements)
            }
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            configuration: UIContextMenuConfiguration,
            highlightPreviewForItemWithIdentifier identifier: any NSCopying
        ) -> UITargetedPreview? {
            makeTargetedPreview()
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            configuration: UIContextMenuConfiguration,
            dismissalPreviewForItemWithIdentifier identifier: any NSCopying
        ) -> UITargetedPreview? {
            makeTargetedPreview()
        }

        private func makeTargetedPreview() -> UITargetedPreview? {
            guard let view = interactionView, view.window != nil else { return nil }

            let parameters = UIPreviewParameters()
            parameters.backgroundColor = parent.previewBackgroundColor
            parameters.visiblePath = parent.isCircular
                ? UIBezierPath(ovalIn: view.bounds)
                : UIBezierPath(roundedRect: view.bounds, cornerRadius: parent.cornerRadius)

            return UITargetedPreview(view: view, parameters: parameters)
        }

        private static func makeMenuElement(from item: NativeContextMenuItem) -> UIMenuElement? {
            switch item {
            case .action(let action):
                return UIAction(
                    title: action.title,
                    image: action.systemImage.flatMap { UIImage(systemName: $0) },
                    attributes: action.isDestructive ? .destructive : []
                ) { _ in
                    action.handler()
                }
            case .submenu(let title, let systemImage, let children):
                let childElements = children.compactMap(makeMenuElement)
                guard !childElements.isEmpty else { return nil }
                return UIMenu(
                    title: title,
                    image: systemImage.flatMap { UIImage(systemName: $0) },
                    children: childElements
                )
            case .section(let items):
                let childElements = items.compactMap(makeMenuElement)
                guard !childElements.isEmpty else { return nil }
                return UIMenu(title: "", options: .displayInline, children: childElements)
            }
        }
    }
}

#if DEBUG
#Preview("原生上下文菜单容器") {
    NativeContextMenuContainer(
        cornerRadius: 14,
        isCircular: false,
        accessibilityLabel: "示例歌单卡片",
        onTap: {},
        actions: [
            NativeContextMenuAction(title: "立即播放", systemImage: "play", handler: {}),
            NativeContextMenuAction(title: "固定到侧边栏", systemImage: "pin", handler: {})
        ]
    ) {
        RoundedRectangle(cornerRadius: 14)
            .fill(.tint.opacity(0.18))
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: "hand.tap")
                        .font(.title2)
                    Text("长按查看菜单")
                        .font(.subheadline)
                }
            }
    }
    .frame(width: 160, height: 160)
    .padding(24)
}
#endif
#endif
