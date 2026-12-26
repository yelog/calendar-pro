import SwiftUI

extension EnvironmentValues {
    @Entry var usesLiquidGlass = false
}

extension View {
    // Each AppKit hosting controller has its own SwiftUI environment.
    @MainActor @ViewBuilder
    func calendarTheme(_ store: SettingsStore?) -> some View {
        if let store {
            modifier(CalendarThemeModifier(store: store))
        } else {
            self
        }
    }

    func themeControlGlass(interactive: Bool = false, in shape: some Shape = Capsule()) -> some View {
        modifier(ThemeControlGlass(interactive: interactive, shape: shape, tint: nil))
    }

    func themePopoverControl(interactive: Bool = true, in shape: some Shape = Capsule()) -> some View {
        // A light neutral tint separates the controls even over a blank document.
        modifier(ThemeControlGlass(interactive: interactive, shape: shape, tint: .primary.opacity(0.12)))
    }

    @ViewBuilder
    func themeGlassGroup() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 0) { self }
        } else {
            self
        }
        #else
        self
        #endif
    }

    func themeActionButton() -> some View {
        modifier(ThemeActionButton())
    }

    func themePopoverBackground(classic: Color = Color(nsColor: .windowBackgroundColor)) -> some View {
        // NSPopover already blends its background with the windows behind it.
        background { ThemeBackground(shape: Rectangle(), classic: classic, material: nil) }
    }

    func calendarToolPanel() -> some View {
        padding(PopoverSurfaceMetrics.outerPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .themePanelBackground { CalendarToolSurface() }
    }

    func themePanelBackground(material: Material = .thickMaterial, @ViewBuilder classic: () -> some View) -> some View {
        background {
            ThemeBackground(
                shape: RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous),
                classic: classic(),
                material: material
            )
        }
    }
}

private struct CalendarToolSurface: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous)
        shape.fill(PopoverSurfaceMetrics.floatingPanelBaseFill(for: colorScheme))
            .overlay(shape.fill(PopoverSurfaceMetrics.floatingPanelTintOverlay(accent: .accentColor, for: colorScheme)))
            .overlay(shape.stroke(PopoverSurfaceMetrics.floatingPanelBorderColor(for: colorScheme), lineWidth: 1))
    }
}

private struct CalendarThemeModifier: ViewModifier {
    @ObservedObject var store: SettingsStore

    func body(content: Content) -> some View {
        content.environment(\.usesLiquidGlass, store.themeStyle.effectiveStyle == .liquidGlass)
    }
}

private struct ThemeControlGlass<S: Shape>: ViewModifier {
    @Environment(\.usesLiquidGlass) private var usesLiquidGlass
    let interactive: Bool
    let shape: S
    let tint: Color?

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let glass = Glass.regular.tint(tint).interactive(interactive)
            content.glassEffect(usesLiquidGlass ? glass : .identity, in: shape)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct ThemeActionButton: ViewModifier {
    @Environment(\.usesLiquidGlass) private var usesLiquidGlass

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), usesLiquidGlass {
            content.buttonStyle(.glass)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct ThemeBackground<S: Shape, Classic: View>: View {
    @Environment(\.usesLiquidGlass) private var usesLiquidGlass
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S
    let classic: Classic
    let material: Material?

    var body: some View {
        if !usesLiquidGlass {
            classic
        } else if reduceTransparency || contrast == .increased {
            shape.fill(Color(nsColor: .windowBackgroundColor))
        } else if let material {
            shape.fill(material)
        }
    }
}
