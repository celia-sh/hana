import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

extension View {
    @ViewBuilder
    func hanaSearchInput(text: Binding<String>, isEnabled: Bool) -> some View {
        if isEnabled {
            // No .searchPresentationToolbarBehavior(.avoidHidingContent): with the field
            // at the bottom (search tab, iPhone), it left an empty bar-height strip above
            // the content.
            searchable(text: text, prompt: "关键词")
        } else {
            self
        }
    }

    /// Filter field for a list page. On macOS it sits in the window toolbar's trailing
    /// edge like Finder and Mail; the automatic placement puts a full-width bar under
    /// the top tabs.
    @ViewBuilder
    func hanaFilterSearchable(text: Binding<String>, prompt: LocalizedStringKey) -> some View {
#if os(macOS)
        searchable(text: text, placement: .toolbar, prompt: Text(prompt))
#else
        searchable(text: text, prompt: Text(prompt))
#endif
    }

    /// Gives a list row the iOS inset-grouped card on macOS, whose lists have no
    /// grouped style: a rounded fill with the window's 16pt corner (what AppKit
    /// reports for Hana's window), no separators, and content clipped to the card
    /// so a horizontal strip scrolls to its edges. The card is drawn on the row's
    /// content, not as the row background, which on macOS spans the full list
    /// width past the grid's margins. iOS already draws it through `.insetGrouped`.
    @ViewBuilder
    func hanaGroupedCardRow() -> some View {
#if os(macOS)
        padding(.vertical, 8)
            .background(.quinary, in: .rect(cornerRadius: 16, style: .continuous))
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
#else
        self
#endif
    }

    /// Confirmation for a destructive action. The alert hangs off a clear background
    /// view with its own neutral tint: under the app's pink tint the cancel button
    /// came out nearly the same colour as the red destructive one, so both read as
    /// the emphasised choice. The page keeps its tint.
    func hanaDestructiveAlert<Actions: View, Message: View>(
        _ title: LocalizedStringKey,
        isPresented: Binding<Bool>,
        @ViewBuilder actions: () -> Actions,
        @ViewBuilder message: () -> Message
    ) -> some View {
        hanaDestructiveAlert(title: Text(title), isPresented: isPresented, actions: actions, message: message)
    }

    @_disfavoredOverload
    func hanaDestructiveAlert<Actions: View, Message: View>(
        _ title: String,
        isPresented: Binding<Bool>,
        @ViewBuilder actions: () -> Actions,
        @ViewBuilder message: () -> Message
    ) -> some View {
        hanaDestructiveAlert(title: Text(verbatim: title), isPresented: isPresented, actions: actions, message: message)
    }

    private func hanaDestructiveAlert<Actions: View, Message: View>(
        title: Text,
        isPresented: Binding<Bool>,
        @ViewBuilder actions: () -> Actions,
        @ViewBuilder message: () -> Message
    ) -> some View {
        let actions = actions()
        let message = message()
        return background {
            Color.clear
                .alert(title, isPresented: isPresented) {
                    actions
                } message: {
                    message
                }
                .tint(.primary)
        }
    }

    func hanaDestructiveAlert<Actions: View>(
        _ title: LocalizedStringKey,
        isPresented: Binding<Bool>,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        hanaDestructiveAlert(title, isPresented: isPresented, actions: actions) {
            EmptyView()
        }
    }

    @ViewBuilder
    func hanaNavigationSubtitle(_ subtitle: String?) -> some View {
#if os(macOS)
        if let subtitle {
            navigationSubtitle(subtitle)
        } else {
            self
        }
#else
        self
#endif
    }

    @ViewBuilder
    func hanaSystemBackground() -> some View {
#if canImport(UIKit)
        background(Color(uiColor: .systemBackground))
#elseif canImport(AppKit)
        background(Color(nsColor: .windowBackgroundColor))
#else
        background(Color.clear)
#endif
    }

    @ViewBuilder
    func hanaMobileNavigationChrome() -> some View {
#if os(iOS)
        navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarBackground(.visible, for: .tabBar)
#else
        self
#endif
    }

    /// `hidden` turns the effect off while nothing has scrolled under the bar:
    /// otherwise it blurs the top of the page even at rest.
    @ViewBuilder
    func hanaHomeTopScrollEdgeSoft(hidden: Bool = false) -> some View {
#if os(iOS)
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: .top)
                .scrollEdgeEffectHidden(hidden, for: .top)
        } else {
            self
        }
#else
        self
#endif
    }

    /// Titles a sheet and gives it the platform's sheet layout. iOS uses the inline
    /// navigation bar title. macOS sheets have no title bar, so the title sits at the
    /// top of the content, and forms use the grouped style (as in System Settings)
    /// instead of the default right-aligned label column.
    func hanaSheetChrome(title: LocalizedStringKey) -> some View {
        hanaSheetChrome(title: Text(title))
    }

    @_disfavoredOverload
    func hanaSheetChrome(title: String) -> some View {
        hanaSheetChrome(title: Text(verbatim: title))
    }

    @ViewBuilder
    private func hanaSheetChrome(title: Text) -> some View {
#if os(macOS)
        formStyle(.grouped)
            .navigationTitle(title)
            .toolbar(removing: .title)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .safeAreaInset(edge: .top, spacing: 0) {
                title
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
            }
#else
        navigationTitle(title)
            .hanaInlineNavigationTitleDisplayMode()
#endif
    }

    /// macOS sheets size to their content; give text-entry sheets a comfortable width.
    @ViewBuilder
    func hanaMacOSSheetFrame(width: CGFloat) -> some View {
#if os(macOS)
        frame(width: width)
#else
        self
#endif
    }

    @ViewBuilder
    func hanaInlineNavigationTitleDisplayMode() -> some View {
#if os(iOS)
        navigationBarTitleDisplayMode(.inline)
#else
        self
#endif
    }

    @ViewBuilder
    func hanaPreviewImagePagerStyle(showIndex: Bool) -> some View {
#if os(iOS)
        tabViewStyle(.page(indexDisplayMode: showIndex ? .automatic : .never))
#else
        self
#endif
    }

    @ViewBuilder
    func hanaEmailKeyboard() -> some View {
#if canImport(UIKit)
        keyboardType(.emailAddress)
#else
        self
#endif
    }

    @ViewBuilder
    func hanaURLKeyboard() -> some View {
#if canImport(UIKit)
        keyboardType(.URL)
#else
        self
#endif
    }

    @ViewBuilder
    func hanaTextInputAutocapitalizationNever() -> some View {
#if canImport(UIKit)
        textInputAutocapitalization(.never)
#else
        self
#endif
    }

    @ViewBuilder
    func hanaNumberKeyboard() -> some View {
#if canImport(UIKit)
        keyboardType(.numberPad)
#else
        self
#endif
    }
}

enum Pasteboard {
    static var string: String? {
        get {
#if canImport(UIKit)
            UIPasteboard.general.string
#elseif canImport(AppKit)
            NSPasteboard.general.string(forType: .string)
#else
            nil
#endif
        }
        set {
#if canImport(UIKit)
            UIPasteboard.general.string = newValue
#elseif canImport(AppKit)
            NSPasteboard.general.clearContents()
            if let newValue {
                NSPasteboard.general.setString(newValue, forType: .string)
            }
#endif
        }
    }
}
