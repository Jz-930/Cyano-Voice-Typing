#if DEBUG
import SwiftUI

struct DebugMenu: View {
    let model: AppModel

    var body: some View {
        Button("合成语音听写到测试窗口") { DebugDictation.run(model: model) }
            .disabled(model.phase != .idle)
        Menu("浮窗样例") {
            ForEach(AppModel.debugPanelSamples, id: \.self) { sample in
                Button(sample) { model.debugShowPanel(sample) }
            }
        }
    }
}
#endif
