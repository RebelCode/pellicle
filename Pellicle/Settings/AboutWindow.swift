import AppKit
import SwiftUI

final class AboutWindowController: NSWindowController {
    private static var shared: AboutWindowController?

    static func show(behindOthers: Bool = false) {
        let controller = shared ?? AboutWindowController()
        shared = controller
        if behindOthers {
            controller.window?.orderBack(nil)
        } else {
            controller.showWindow(nil)
            controller.window?.orderFrontRegardless()
        }
    }

    private init() {
        let window = NSWindow(contentViewController: NSHostingController(rootView: AboutView()))
        window.title = "About Pellicle"
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

enum AppInfo {
    static let tagline = "Screenshots, annotations and screen recordings for macOS, from the menu bar."
    static let repository = URL(string: "https://github.com/jgalea/pellicle")!
}

private struct AboutView: View {
    @State private var showingLicense = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "Version \(short) (\(build))"
    }

    private var copyright: String {
        Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("Pellicle")
                .font(Design.Typography.title.font)
                .padding(.top, Design.Space.md)
            Text(version)
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            Text(AppInfo.tagline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Design.Space.lg)
            Text(copyright)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, Design.Space.lg)
            HStack(spacing: Design.Space.lg) {
                Button(showingLicense ? "Hide License" : "MIT License") {
                    showingLicense.toggle()
                }
                Link("GitHub", destination: AppInfo.repository)
            }
            .buttonStyle(.link)
            .font(.callout)
            .padding(.top, Design.Space.xs)
            if showingLicense {
                ScrollView {
                    Text(Self.licenseText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Design.Space.sm)
                }
                .frame(height: 150)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Design.Radius.sm, style: .continuous))
                .padding(.top, Design.Space.md)
            }
        }
        .padding(.horizontal, Design.Space.xxl)
        .padding(.top, 40)
        .padding(.bottom, Design.Space.xxl)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        .ignoresSafeArea()
    }

    private static let licenseText = """
    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
    """
}
