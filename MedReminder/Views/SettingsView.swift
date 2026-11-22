import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(MealTimes.Key.wake) private var wake = MealTimes.standard.wake
    @AppStorage(MealTimes.Key.breakfast) private var breakfast = MealTimes.standard.breakfast
    @AppStorage(MealTimes.Key.lunch) private var lunch = MealTimes.standard.lunch
    @AppStorage(MealTimes.Key.dinner) private var dinner = MealTimes.standard.dinner
    @AppStorage(MealTimes.Key.bedtime) private var bedtime = MealTimes.standard.bedtime
    @AppStorage(MealTimes.Key.snooze) private var snooze = 10
    @AppStorage(FollowUpSettings.Key.enabled) private var followUpEnabled = FollowUpSettings.standard.enabled
    @AppStorage(FollowUpSettings.Key.interval) private var followUpInterval = FollowUpSettings.standard.intervalMinutes
    @AppStorage(FollowUpSettings.Key.count) private var followUpCount = FollowUpSettings.standard.count

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Wake up", selection: $wake.asDate, displayedComponents: .hourAndMinute)
                    DatePicker("Breakfast", selection: $breakfast.asDate, displayedComponents: .hourAndMinute)
                    DatePicker("Lunch", selection: $lunch.asDate, displayedComponents: .hourAndMinute)
                    DatePicker("Dinner", selection: $dinner.asDate, displayedComponents: .hourAndMinute)
                    DatePicker("Bedtime", selection: $bedtime.asDate, displayedComponents: .hourAndMinute)
                } header: {
                    Text("Daily routine")
                } footer: {
                    Text("Reminders are placed around these times. \"Before meal\" is \(-ScheduleEngine.beforeMealOffset) minutes earlier, \"after meal\" is \(ScheduleEngine.afterMealOffset) minutes later. Suggested times stay between wake-up and bedtime; only every-N-hours schedules and medications best taken before breakfast can fall outside them.")
                }

                Section("Snooze") {
                    Picker("Snooze length", selection: $snooze) {
                        ForEach([5, 10, 15, 30], id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                }

                Section {
                    Toggle("Remind me again", isOn: $followUpEnabled)
                    if followUpEnabled {
                        Picker("Wait", selection: $followUpInterval) {
                            ForEach([15, 30, 60], id: \.self) { Text("\($0) minutes").tag($0) }
                        }
                        Picker("Repeat", selection: $followUpCount) {
                            ForEach(Array(1...NotificationBudget.maxNudgesPerDose), id: \.self) {
                                Text("\($0) time\($0 == 1 ? "" : "s")").tag($0)
                            }
                        }
                    }
                } header: {
                    Text("Missed doses")
                } footer: {
                    Text("If you haven't confirmed a dose, you'll get another reminder. They stop as soon as you confirm or skip, and never run into your next dose.")
                }

                Section {
                    Button("Notification settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                } footer: {
                    Text("Allow notifications, and consider Time Sensitive alerts, so reminders break through Focus modes.")
                }

                #if DEBUG
                Section("Debug") {
                    NavigationLink("Scan spike bench") { ScanSpikeBenchView() }
                }
                #endif

                Section("About") {
                    Text("RemindRx helps you remember your medications. It does not give medical advice. Always follow your prescriber's and pharmacist's instructions.")
                        .font(Theme.Font.caption).foregroundStyle(Theme.Palette.inkMuted)
                }
            }
            .navigationTitle("Settings")
            .onAppear { followUpCount = min(followUpCount, NotificationBudget.maxNudgesPerDose) }   // older builds allowed 3
            .onChange(of: [wake, breakfast, lunch, dinner, bedtime]) { _, _ in
                Task { await Rescheduler.run(context) }
            }
            .onChange(of: [followUpEnabled ? 1 : 0, followUpInterval, followUpCount]) { _, _ in
                Task { await Rescheduler.run(context) }
            }
        }
    }
}
