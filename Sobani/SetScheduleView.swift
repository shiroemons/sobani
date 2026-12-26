import SwiftUI

struct SetTransitionEditor: View {
    @Binding var transition: SetTransition

    var body: some View {
        Picker("演出", selection: $transition.style) {
            ForEach(SetTransition.Style.allCases, id: \.self) { Text($0.rawValue) }
        }
        if transition.style != .instant {
            Slider(value: $transition.duration, in: 0.1...5, step: 0.1) {
                Text("時間")
            }
            Text("\(transition.duration, specifier: "%.1f") 秒").monospacedDigit()
        }
    }
}
