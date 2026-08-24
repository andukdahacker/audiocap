import AudioCapKit
import SwiftUI

struct ContentView: View {
    @StateObject private var model = RecorderModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AudioCap").font(.title2).bold()
                Text("Record the audio your Mac is playing.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Form {
                // Source
                HStack(spacing: 6) {
                    Picker("Source", selection: $model.selectedSourceID) {
                        ForEach(model.sources) { Text($0.label).tag($0.id) }
                    }
                    Button {
                        model.refreshSources()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Refresh the list of apps currently producing audio")
                    .disabled(model.isRecording)
                }

                // Format (+ bitrate for mp3)
                Picker("Format", selection: $model.format) {
                    ForEach(OutputFormat.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                if model.format == .mp3 {
                    Picker("Bitrate", selection: $model.mp3Bitrate) {
                        ForEach(model.bitrateChoices, id: \.self) { Text("\($0) kbps").tag($0) }
                    }
                }

                // Output file
                HStack {
                    Text(model.outputURL.lastPathComponent)
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Choose…") { model.chooseOutput() }
                }
                .padding(.top, 2)
            }
            .disabled(model.isRecording)

            Divider()

            // Level meter + timer
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: model.levelFraction)
                    .tint(model.levelFraction > 0.9 ? .red : .green)
                HStack {
                    Label(model.elapsedText, systemImage: "clock")
                        .monospacedDigit()
                    Spacer()
                    Text(model.levelDbText)
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.callout)
            }

            // Record / Stop
            Button {
                model.toggle()
            } label: {
                Label(model.isRecording ? "Stop" : "Record",
                      systemImage: model.isRecording ? "stop.fill" : "record.circle")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(model.isRecording ? .red : .accentColor)
            .keyboardShortcut(.defaultAction)

            // Status / errors
            if let status = model.statusMessage, !model.isRecording {
                Label(status, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green).font(.callout)
            }
            if let err = model.errorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.needsPermissionHelp {
                        Button("Open Privacy Settings → Screen & System Audio Recording") {
                            model.openPermissionSettings()
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 470)
        .fixedSize(horizontal: false, vertical: true)
    }
}
