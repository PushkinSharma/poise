import SwiftUI

/// Photos of the user's own postures, each marked good or bad.
struct PosturesView: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var store: PostureStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(20)
            Divider()
            if store.examples.isEmpty {
                Text("No postures yet. Capture one, or keep working and your common ones will show up here.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 320)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 16)], spacing: 20) {
                        // Unanswered first; the rest stay newest first.
                        ForEach(store.unanswered + store.examples.filter { $0.verdict != nil }) { example in
                            PostureCard(example: example, photo: store.photo(of: example)) {
                                store.setVerdict($0, for: example.id)
                            } onDelete: {
                                store.remove(example)
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
        .frame(width: 760, height: 620)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Which of these are good?").font(.headline)
                Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Photograph postures I often sit in", isOn: $monitor.preferences.collectsPostures)
                    .padding(.top, 6)
            }
            Spacer(minLength: 0)
            Button(monitor.isCapturing ? "Cancel" : "Capture Posture") {
                monitor.isCapturing ? monitor.cancelCapture() : monitor.capturePosture()
            }
            .buttonStyle(.borderedProminent)
            .disabled(!monitor.isCalibrated)
        }
    }

    private var message: String {
        if !monitor.isCalibrated { return "Calibrate in Live View first, so postures have something to be compared with." }
        switch monitor.capture {
        case .waiting: return "Get into the posture and hold it. The photo is taken after 5 seconds, with a chime."
        case .failed: return "Your face wasn't clear enough. Try again."
        case .idle: return "Your answers overrule the app's own judgment. Photos stay on this Mac."
        }
    }
}

private struct PostureCard: View {
    let example: PostureExample
    let photo: URL
    let onAnswer: (Verdict) -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            picture
                .aspectRatio(4.0 / 3, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(border, lineWidth: 3))
            Text(caption).font(.callout)
            HStack {
                Button("Good") { onAnswer(.good) }
                Menu("Bad") {
                    ForEach(Habit.allCases.filter(\.needsCalibration)) { habit in
                        Button(habit.title) { onAnswer(.bad(habit)) }
                    }
                }
                .fixedSize()
                Spacer()
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Delete photo")
            }
            .controlSize(.small)
        }
    }

    @ViewBuilder private var picture: some View {
        if let image = NSImage(contentsOf: photo) {
            Image(nsImage: image).resizable()
        } else {
            Rectangle().fill(.quaternary)
        }
    }

    private var border: Color {
        switch example.verdict {
        case .good: return .green
        case .bad: return .orange
        case nil: return .clear
        }
    }

    private var caption: String {
        switch (example.verdict, example.guess) {
        case (.good, _): return "You said: good"
        case (.bad(let habit), _): return "You said: \(habit.title.lowercased())"
        case (nil, .good): return "Looks fine to me. Agree?"
        case (nil, .bad(let habit)): return "Looks like \(habit.title.lowercased()). Agree?"
        }
    }
}
