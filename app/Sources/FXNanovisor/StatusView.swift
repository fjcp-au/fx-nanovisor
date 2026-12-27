import NanovisorCore
import SwiftUI

/// The window: whether it's serving, whether FXMacroscope is running, and the last action.
struct StatusView: View {
  let model: Nanovisor

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        light(servingColor)
        Text(model.servingLine).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
      }
      HStack(alignment: .firstTextBaseline) {
        light(model.app.isRunning ? .green : .gray)
        Text(model.appLine)
      }
      HStack(alignment: .firstTextBaseline) {
        light(actionColor)
        Text(model.actionLine).fixedSize(horizontal: false, vertical: true)
      }
      Text("FXNanovisor \(model.version) · log: \(model.logPath)")
        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
    }
    .padding(16)
    .frame(width: 460, alignment: .leading)
  }

  private func light(_ color: Color) -> some View {
    Circle().fill(color).frame(width: 9, height: 9)
  }

  private var servingColor: Color {
    switch model.serving {
    case .serving: .green
    case .readingToken: .orange
    default: .red
    }
  }

  private var actionColor: Color {
    switch model.lastAction?.progress {
    case nil: .gray
    case .done(.success): .green
    case .done(.failure): .red
    default: .orange
    }
  }
}
