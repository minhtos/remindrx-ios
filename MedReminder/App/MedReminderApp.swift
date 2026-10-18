import SwiftUI
import SwiftData
import UserNotifications

@main
struct MedReminderApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        UserDefaults.standard.register(defaults: MealTimes.defaultsDictionary)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .tint(Theme.Palette.primary)
        }
        .modelContainer(for: [Medication.self, DoseEvent.self])
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    private let notificationDelegate = NotificationDelegate()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = notificationDelegate
        NotificationScheduler.shared.registerCategories()
        return true
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Onboarding.Key.completed) private var onboardingCompleted = false

    var body: some View {
        TabView {
            TodayView()
                .tabItem { Label("Today", systemImage: "checklist") }
            MedicationsView()
                .tabItem { Label("Medications", systemImage: "pills") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .task {
            // On first run the notification prompt waits until onboarding (which explains it) is closed.
            if onboardingCompleted { _ = await NotificationScheduler.shared.requestAuthorization() }
            await Rescheduler.run(context)
        }
        .fullScreenCover(isPresented: Binding(get: { !onboardingCompleted }, set: { if !$0 { onboardingCompleted = true } })) {
            OnboardingView { onboardingCompleted = true }
        }
        .onChange(of: onboardingCompleted) { _, completed in
            guard completed else { return }
            Task {
                _ = await NotificationScheduler.shared.requestAuthorization()
                await Rescheduler.run(context)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Self-heal: rebuild reminders every time the app comes to the foreground.
            if phase == .active { Task { await Rescheduler.run(context) } }
        }
    }
}
