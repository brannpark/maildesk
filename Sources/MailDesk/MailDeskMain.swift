import MailDeskAppKit
import SwiftUI

/// MailDesk as published here: no plugins. (MailDesk Pro's executable is the same with its
/// plugins set before the scenes are built.)
@main
struct MailDeskMain: App {
    @NSApplicationDelegateAdaptor(MailDeskAppDelegate.self) private var delegate

    var body: some Scene { MailDeskScenes() }
}
