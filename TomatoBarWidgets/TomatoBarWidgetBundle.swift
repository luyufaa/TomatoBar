import SwiftUI
import WidgetKit

@main
struct TomatoBarWidgetBundle: WidgetBundle {
    var body: some Widget {
        TomatoBarTimerWidget()
        if #available(macOS 26.0, *) {
            TomatoBarTimerControlWidget()
            TomatoBarEyeRestControlWidget()
        }
    }
}
