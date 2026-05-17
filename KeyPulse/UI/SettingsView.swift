import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings

    @State private var nudgeFloorText: String = ""

    var body: some View {
        Form {
            Section("Thresholds") {
                LabeledContent("Approaching") {
                    HStack {
                        Slider(value: $settings.approachingThreshold, in: 0.5...1.5, step: 0.05)
                        Text("\(Int((settings.approachingThreshold * 100).rounded()))%")
                            .frame(width: 44, alignment: .trailing)
                            .monospacedDigit()
                    }
                }
                LabeledContent("Over threshold") {
                    HStack {
                        Slider(value: $settings.overThreshold, in: 0.6...1.6, step: 0.05)
                        Text("\(Int((settings.overThreshold * 100).rounded()))%")
                            .frame(width: 44, alignment: .trailing)
                            .monospacedDigit()
                    }
                }
            }

            Section("Nudge floor") {
                HStack {
                    TextField("Unset", text: $nudgeFloorText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(applyNudgeFloor)
                    Text("kpm")
                        .foregroundColor(.secondary)
                    Button("Apply", action: applyNudgeFloor)
                    Button("Clear") {
                        settings.clearNudgeFloor()
                        nudgeFloorText = ""
                    }
                    .disabled(settings.nudgeFloor == nil && nudgeFloorText.isEmpty)
                }
                Text(settings.nudgeFloor == nil
                     ? "No floor enforced. Threshold tracks the raw 30-day average."
                     : "Threshold will never drop below \(Int(settings.nudgeFloor!)) kpm.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("Working hours") {
                LabeledContent("Start") {
                    timePicker(minutes: Binding(
                        get: { settings.workingHoursStartMinutes },
                        set: { settings.workingHoursStartMinutes = $0 }
                    ))
                }
                LabeledContent("End") {
                    timePicker(minutes: Binding(
                        get: { settings.workingHoursEndMinutes },
                        set: { settings.workingHoursEndMinutes = $0 }
                    ))
                }
            }

            Section("Snooze") {
                Picker("Duration", selection: $settings.snoozeDurationMinutes) {
                    Text("15 min").tag(15)
                    Text("30 min").tag(30)
                    Text("60 min").tag(60)
                }
                .pickerStyle(.segmented)
            }

            Section("Other") {
                Toggle("Sound enabled", isOn: $settings.soundEnabled)
                Stepper(value: $settings.dataRetentionDays, in: 7...365) {
                    Text("Data retention: \(settings.dataRetentionDays) days")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 540)
        .onAppear {
            if let floor = settings.nudgeFloor {
                nudgeFloorText = String(Int(floor))
            }
        }
    }

    private func timePicker(minutes: Binding<Int>) -> some View {
        let hourBinding = Binding<Int>(
            get: { minutes.wrappedValue / 60 },
            set: { minutes.wrappedValue = $0 * 60 + (minutes.wrappedValue % 60) }
        )
        let minuteBinding = Binding<Int>(
            get: { minutes.wrappedValue % 60 },
            set: { minutes.wrappedValue = (minutes.wrappedValue / 60) * 60 + $0 }
        )
        return HStack {
            Picker("Hour", selection: hourBinding) {
                ForEach(0..<24, id: \.self) { hour in
                    Text(String(format: "%02d", hour)).tag(hour)
                }
            }
            .labelsHidden()
            .frame(width: 70)
            Text(":")
            Picker("Minute", selection: minuteBinding) {
                ForEach(0..<60, id: \.self) { minute in
                    Text(String(format: "%02d", minute)).tag(minute)
                }
            }
            .labelsHidden()
            .frame(width: 70)
        }
    }

    private func applyNudgeFloor() {
        let trimmed = nudgeFloorText.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            settings.clearNudgeFloor()
        } else if let value = Double(trimmed), value >= 0 {
            settings.nudgeFloor = value
        }
    }
}
