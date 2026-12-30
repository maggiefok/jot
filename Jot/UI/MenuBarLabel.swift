import AppKit
import SwiftUI

struct MenuBarLabel: View {
    let recorder: Recorder
    let jobs: MeetingJobs

    var body: some View {
        if recorder.phase == .recording {
            HStack {
                Image(nsImage: recorder.needsAttention ? Self.warning : Self.redDot)
                Text(recorder.elapsedText).monospacedDigit()
            }
            .accessibilityLabel("Jot, recording, \(recorder.elapsedText)\(recorder.needsAttention ? ", needs attention" : "")")
        } else if jobs.problem != nil || recorder.problem != nil {
            HStack {
                Image("MenuBarBird")
                Text("!").bold()
            }
            .accessibilityLabel("Jot, something went wrong")
        } else {
            Image("MenuBarBird").accessibilityLabel("Jot")
        }
    }

    /// macOS turns menu bar icons black or white unless the image says it isn't a "template".
    private static let redDot = colored("record.circle.fill", .systemRed)
    private static let warning = colored("exclamationmark.triangle.fill", .systemOrange)

    private static func colored(_ symbol: String, _ color: NSColor) -> NSImage {
        let config = NSImage.SymbolConfiguration(paletteColors: [color])
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = false
        return image
    }
}
