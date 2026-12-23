// MainShell.swift
import SwiftUI

struct MainShell: View {
    @Environment(AppState.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var app = app
        NavigationStack(path: $app.path) {
            // Apple's system tab bar (Liquid Glass on iOS 26). The TabView sits at the root of the one
            // shared NavigationStack, so pushed screens still cover the bar and app.path / deep links
            // behave exactly as before. Each tab is kept alive by TabView (state is preserved).
            ConvoyTabs()
            .task { await app.resumeActiveRideIfNeeded() }
            .navigationBarBackButtonHidden()
            .toolbar(.hidden, for: .navigationBar)
            .task { await app.handlePendingNotificationTap() }
            .onChange(of: app.pendingNotificationTap) { _, _ in
                Task { await app.handlePendingNotificationTap() }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .rideStart:          RideStartingView()
                // A ride with no destination (instant free ride) gets its own screen; planned rides navigate.
                case .rideNav:
                    if app.activeRide?.isFreeRide == true { InstantRideView() } else { RideNavView() }
                case .instantRide:        InstantRideView()
                case .rideComplete:       RideCompleteView()
                case .rideDetails(let id): RideDetailsView(rideID: id)
                case .pastRide(let id):   PastRideView(pastID: id)
                case .shareCard:          ShareCardView()
                case .profile:            ProfileView()
                case .achievements:       AchievementsView()
                case .level:              LevelView()
                case .joinCode(let code): JoinCodeView(initialCode: code)
                case .joinCrew(let code): JoinCrewView(initialCode: code)
                case .notificationSettings: NotificationSettingsView()
                case .joinFound:          JoinFoundView()
                case .myRides:            MyRidesView()
                case .crewDetail(let id): CrewDetailView(crewID: id)
                case .newCrew:            NewCrewView()
                case .crewInvite(let id): CrewInviteView(crewID: id)
                case .inviteFriends:      InviteFriendsView()
                case .discoverSearch, .discoverSaved, .discoverMap, .discoverRoutes, .discoverPlaces,
                     .placeCategory, .placeDetail, .routeDetail, .scenic, .scenicCollection,
                     .surprise, .surpriseFeed, .explore, .hub, .planHandoff:
                    DiscoverDestination(route: route)
                case .garage:             GarageView()
                case .document(let n):    DocumentView(name: n)
                case .mileageIntro:       MileageIntroView()
                case .logFillUp:          LogFillUpView()
                case .mileageProgress:    MileageProgressView()
                case .mileageResults:     MileageResultsView()
                case .inviteCode(let id): InviteCodeView(rideID: id) // ✅ Fixed
                case .planWho:            PlanWhoView()
                case .pickCrews:          PlanPickerView(kind: .crews)
                case .pickFriends:        PlanPickerView(kind: .friends)
                case .planDetails:        PlanDetailsView()
                case .planMap:            PlanMapView()
                case .planRoutes:         PlanRoutesView()
                case .planReview:         PlanReviewView()
                case .planCreated:        PlanCreatedView()
                case .notifications:      NotificationView()
                case .riderProfile(let id): RiderProfileView(riderID: id)
                case .rideRequests(let id): RideRequestsView(rideID: id)
                case .allRiders:          AllRidersView()
                case .userSearch(let ctx): UserSearchView(context: ctx)
                case .chatbot:            ChatbotView()
                case .emergencyContacts:  EmergencyContactsView()
                case .medicalID:          MedicalIDView()
                case .sosHistory:         SOSHistoryView()
                case .emergencyQR:        EmergencyQRView()
                case .account:            AccountView()
                case .placeholder(let t): PlaceholderScreen(title: t, canPop: true)
                }
            }
        }
        // A ride keeps running on every screen. Tabs: a live dot on the Ride tab and a "Riding now"
        // state on the Home ride card. Pushed screens: a small round button back to the ride map.
        .overlay(alignment: .bottomTrailing) {
            ZStack(alignment: .bottomTrailing) {
                if ActiveRideSession.shared.isActive, !app.path.isEmpty, app.path.last != .rideNav, app.path.last != .instantRide {
                    RideLiveMiniButton()
                        .padding(.trailing, 16)
                        .padding(.bottom, 120)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            // Stays put behind the keyboard instead of riding up over form fields.
            .ignoresSafeArea(.keyboard)
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: ActiveRideSession.shared.isActive)
        .overlay(alignment: .top) { GroupRideBanners() }
        .sheet(item: Binding(get: { ActiveRideSession.shared.isNavVisible ? nil : SOSAlertStore.shared.shown }, set: { SOSAlertStore.shared.shown = $0 })) { SOSAlertView(alert: $0) }
        .task { await SafetyStore.shared.resumePending() }
        // One-time spotlight tour for new riders (and on request from Account).
        .overlay { HomeTourOverlay() }
        // Ride alerts only matter once you ride with others: ask for notifications then, not at launch.
        .onChange(of: app.lastCreatedRideID) { _, id in if id != nil { askForRideAlerts() } }
        .onChange(of: app.lastJoinedRideID) { _, id in if id != nil { askForRideAlerts() } }
        .onChange(of: app.newCrewID) { _, id in if id != nil { askForRideAlerts() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await ActiveRideSession.shared.resync() }
                Task { await app.ridesChangedOnServer(ifOlderThan: 30) }
                Task { await SOSAlertStore.shared.refresh(ifOlderThan: 10) }
                Task { await SafetyStore.shared.resumePending() }
            }
        }
    }
}

/// The three tabs. Ellis is not a tab: it floats beside the bar (EllisDockButton) and opens the chat.
extension MainShell {
    fileprivate func askForRideAlerts() {
        Task { await PushNotificationManager.shared.requestAuthorizationAndRegister() }
    }
}

private struct ConvoyTabs: View {
    @Environment(AppState.self) private var app

    enum Item: Hashable { case ride, discover, crew, ellis }

    private var selection: Binding<Item> {
        Binding(
            get: {
                switch app.tab { case .ride: .ride; case .discover: .discover; case .crew: .crew }
            },
            set: { new in
                switch new {
                case .ride: app.tab = .ride
                case .discover: app.tab = .discover
                case .crew: app.tab = .crew
                case .ellis: app.push(.chatbot)
                }
            })
    }

    /// Follows the tab bar: true while it is minimised by scrolling down, so Ellis shrinks with it.
    @State private var ellisCompact = false

    /// Live ride: the Ride tab shows a "Live" badge (was a pulsing dot on the custom bar).
    private var rideBadge: Text? { ActiveRideSession.shared.isActive ? Text("Live") : nil }

    var body: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: selection) {
                Tab("Ride", systemImage: "motorcycle", value: Item.ride) { HomeView() }
                    .badge(rideBadge)
                Tab("Discover", systemImage: "map", value: Item.discover) { DiscoverView() }
                Tab("Crew", systemImage: "person.3", value: Item.crew) { CrewView() }
            }
            .modifier(MinimizeOnScroll())
            .overlay(alignment: .bottomTrailing) { DockButtons(compact: ellisCompact) }
            .task {
                // Follow the system bar's real minimised state (it changes on scroll and when the rider taps it).
                while !Task.isCancelled {
                    if let c = TabBarState.isMinimized(), c != ellisCompact { ellisCompact = c }
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
        } else {
            TabView(selection: selection) {
                HomeView().tabItem { Label("Ride", systemImage: "motorcycle") }.tag(Item.ride).badge(rideBadge)
                DiscoverView().tabItem { Label("Discover", systemImage: "map") }.tag(Item.discover)
                CrewView().tabItem { Label("Crew", systemImage: "person.3") }.tag(Item.crew)
            }
            .overlay(alignment: .bottomTrailing) { DockButtons(compact: false) }
        }
    }
}

/// Beside the tab bar: the instant-ride arrow, with Ellis floating just above it.
private struct DockButtons: View {
    var compact: Bool
    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            EllisDockButton(compact: compact)
                .padding(.trailing, 2)
                .offset(y: compact ? 14 : 0)
            InstantRideButton(compact: compact)
                .tourAnchor(.record)
        }
        .padding(.trailing, 6)   // even space between the tab bar, the arrow and the screen edge
        .padding(.bottom, -7)   // centre the arrow on the system tab bar, which sits into the bottom safe area
        .animation(.spring(response: 0.42, dampingFraction: 0.72), value: compact)
    }
}

/// Ellis's helmet floating beside the tab bar (not inside it). It moves with the bar: when the bar minimises on
/// scroll down, Ellis shrinks and drops with it; on scroll up both spring back. It also pops in on launch.
private struct EllisDockButton: View {
    @Environment(AppState.self) private var app
    var compact: Bool
    @State private var shown = false
    @State private var taps = 0

    var body: some View {
        Button { taps += 1; app.push(.chatbot) } label: {
            // No glass: the helmet floats on its own beside the bar, with a soft shadow to lift it off the content.
            Image("ellis_mascot").resizable().scaledToFit().frame(width: 46, height: 46)
                .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(PressScale())
        .scaleEffect(shown ? (compact ? 0.8 : 1) : 0.3)
        .opacity(shown ? 1 : 0)
        .rotationEffect(.degrees(shown ? 0 : -25))
        .offset(y: compact ? 4 : 0)
        .symbolEffect(.bounce, value: taps)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .animation(.spring(response: 0.42, dampingFraction: 0.72), value: compact)
        .accessibilityLabel("Ask Ellis")
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.6).delay(0.25)) { shown = true }
        }
    }
}

/// Reads whether the iOS 26 tab bar is minimised, with public UIKit only: when minimised, the wide
/// tab platter is hidden and only a small round button stays visible inside the UITabBar.
@MainActor private enum TabBarState {
    private static weak var bar: UITabBar?
    static func isMinimized() -> Bool? {
        // The tree walk is done once; after that the bar is reused while it's still on screen.
        if bar?.window == nil {
            guard let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return nil }
            bar = find(in: win)
        }
        guard let bar else { return nil }
        let visible = bar.subviews.filter { !$0.isHidden && $0.alpha > 0.01 && $0.bounds.width > 0 }
        guard !visible.isEmpty else { return nil }
        return !visible.contains { $0.bounds.width > 120 }
    }
    private static func find(in v: UIView) -> UITabBar? {
        if let t = v as? UITabBar { return t }
        for s in v.subviews { if let t = find(in: s) { return t } }
        return nil
    }
}

/// iOS 26: the bar shrinks while scrolling down and comes back on scroll up, like Apple's apps.
private struct MinimizeOnScroll: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.tabBarMinimizeBehavior(.onScrollDown) } else { content }
    }
}

/// The Ellis helmet at tab-icon size, drawn in its own colours (not tinted like SF Symbols).
private enum EllisTabIcon {
    static let image: UIImage = {
        let size = CGSize(width: 30, height: 30)
        guard let src = UIImage(named: "ellis_mascot") else { return UIImage(systemName: "bubble.left.fill")! }
        let img = UIGraphicsImageRenderer(size: size).image { _ in src.draw(in: CGRect(origin: .zero, size: size)) }
        return img.withRenderingMode(.alwaysOriginal)
    }()
}

struct PlaceholderScreen: View {
    @Environment(AppState.self) private var app
    var title: String
    var canPop = false
    var body: some View {
        ZStack(alignment: .topLeading) {
            ScreenBackground()
            Text(title)
                .cvText(24, .semibold)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if canPop {
                CircleBackButton { app.pop() }.padding(.leading, 20).padding(.top, 4)
            }
        }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
    }
}
