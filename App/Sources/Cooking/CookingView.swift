import MealieKit
import SwiftUI

/// Resolves the recipe, then hands over to the run view.
struct CookingView: View {
    let target: CookingTarget
    @Environment(RecipeStore.self) private var store

    var body: some View {
        if let detail = store.detail(for: target.recipeID) {
            CookingRunView(detail: detail, target: target)
        } else {
            ContentUnavailableView("Recipe not downloaded", systemImage: "icloud.slash",
                                   description: Text("Open it once while connected to your server."))
                .overlay(alignment: .topLeading) { CloseButton(action: nil).padding() }
        }
    }
}

private struct CookingRunView: View {
    @State private var session: CookingSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(TimerCenter.self) private var timers
    @Environment(CookingCoordinator.self) private var coordinator
    @Environment(RecipeStore.self) private var store
    @AppStorage("cooking.textLevel") private var textLevel = 3
    @ScaledMetric(relativeTo: .title) private var textUnit = 1.0
    @State private var showIngredients = false
    @State private var confirmLeave = false

    static let textSizes: [CGFloat] = [22, 26, 31, 37, 45, 55]

    init(detail: RecipeDetail, target: CookingTarget) {
        _session = State(initialValue: CookingSession(detail: detail, scale: target.scale, fresh: target.fresh,
                                                      startPage: target.page))
    }

    /// System text size scales the step text, but capped: the app has its own size menu.
    private var fontSize: CGFloat { Self.textSizes[min(max(textLevel, 0), Self.textSizes.count - 1)] * min(textUnit, 1.5) }

    var body: some View {
        @Bindable var session = session
        GeometryReader { proxy in
            let wide = proxy.size.width >= 900
            VStack(spacing: 0) {
                header(wide: wide).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                HStack(spacing: 0) {
                    if wide {
                        CookingIngredientsPanel(session: session, highlight: highlighted).frame(width: 360)
                        Divider()
                    }
                    pager
                }
                TimerBar(recipeID: session.detail.id).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                navigationBar.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
        .background(Color(.systemBackground))
        .overlay(alignment: .top) { if !timers.bannerTimers.isEmpty { RingingBanner().padding(.horizontal).padding(.top, 60) } }
        .onChange(of: coordinator.requestedPage, initial: true) {
            guard let page = coordinator.requestedPage else { return }
            coordinator.requestedPage = nil
            showIngredients = false
            withAnimation(reduceMotion ? nil : .snappy) { session.page = min(page, session.donePage) }
        }
        // Here and not on the Done page, which the pager may build before it is reached.
        .onChange(of: session.page, initial: true) { if session.reachDone() { store.recordMade(session.detail.id) } }
        .background { StepKeys(move: move).accessibilityHidden(true) }
        .onAppear { session.begin() }
        .keepsScreenAwake()
        .interactiveDismissDisabled()
        .sheet(isPresented: $showIngredients) {
            CookingIngredientsPanel(session: session, highlight: highlighted, onClose: { showIngredients = false })
                .presentationDetents([.medium, .large])
        }
        .sensoryFeedback(.selection, trigger: session.page)
    }

    private var highlighted: Set<UUID> {
        guard let index = session.stepIndex else { return [] }
        return Set(session.ingredients(forStep: index).map(\.id))
    }

    // MARK: Pieces

    private func header(wide: Bool) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                CloseButton { session.isDone ? leave() : (confirmLeave = true) }
                    .alert("Leave cooking?", isPresented: $confirmLeave) {
                        Button("Save and Leave") { dismiss() }
                        Button("Stop Cooking", role: .destructive) { stopCooking() }
                        Button("Keep cooking", role: .cancel) {}
                    } message: { Text("Save and Leave keeps your place and timers. Stop Cooking clears them.") }
                Spacer(minLength: 0)
                VStack(spacing: 2) {
                    Text(progressTitle).font(.headline).monospacedDigit()
                    if let section = currentSection { Text(section).font(.subheadline).foregroundStyle(Theme.accent).lineLimit(1) }
                }
                .multilineTextAlignment(.center).accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Menu {
                    Picker("Text size", selection: $textLevel) {
                        ForEach(Self.textSizes.indices, id: \.self) { Text(sizeName($0)).tag($0) }
                    }
                } label: { circleIcon("textformat.size") }
                .accessibilityLabel("Text size")
                if !wide {
                    Button { showIngredients = true } label: { circleIcon("list.bullet") }.accessibilityLabel("All ingredients")
                }
            }
            ProgressTrack(fraction: Double(session.page) / Double(max(1, session.donePage)))
        }
        .tint(.primary)
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 6)
    }

    private func circleIcon(_ name: String) -> some View {
        Image(systemName: name).font(.title3.weight(.semibold)).frame(width: 48, height: 48)
            .glassEffect(.regular.interactive(), in: .circle).foregroundStyle(.primary)
    }

    private var pager: some View {
        @Bindable var session = session
        return TabView(selection: $session.page) {
            ForEach(0...session.donePage, id: \.self) { page in
                Group {
                    if page == 0 { GatherPage(session: session, fontSize: fontSize) }
                    else if page == session.donePage { DonePage(session: session, store: store) }
                    else { StepPage(session: session, index: page - 1, fontSize: fontSize, timers: timers) }
                }
                .tag(page)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea(edges: .bottom)
    }

    private var navigationBar: some View {
        HStack(spacing: 14) {
            Button { move(-1) } label: {
                Image(systemName: "chevron.left").font(.title2.weight(.bold)).frame(width: 68, height: 68)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle).disabled(session.page == 0).accessibilityLabel("Previous step")
            Button { session.isDone ? leave() : move(1) } label: {
                HStack { Text(nextTitle); if !session.isDone { Image(systemName: "chevron.right") } }
                    .font(.title3.weight(.bold)).frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.glassProminent).buttonBorderShape(.capsule).tint(Theme.accent)
        }
        .frame(maxWidth: 700)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    // MARK: Behavior

    private func move(_ delta: Int) {
        withAnimation(reduceMotion ? nil : .snappy) { delta > 0 ? session.next() : session.previous() }
    }

    private func stopCooking() {
        session.stop()
        timers.stopCooking(recipeID: session.detail.id)
        dismiss()
    }

    private func leave() {
        if session.isDone { session.finish() }
        dismiss()
    }

    private var progressTitle: String {
        if session.page == 0 { return String(localized: "Gather ingredients") }
        if session.isDone { return String(localized: "cooking.done", defaultValue: "Done", comment: "Cooking is finished") }
        return String(localized: "Step \(session.page) of \(session.stepCount)")
    }

    private var currentSection: String? {
        guard let index = session.stepIndex else { return nil }
        let title = session.detail.steps[...index].last { !($0.sectionTitle ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        return title?.sectionTitle
    }

    private var nextTitle: LocalizedStringKey {
        if session.isDone { return "Close" }
        if session.page == 0 { return session.stepCount > 0 ? "Start cooking" : "Finish" }
        return session.page == session.stepCount ? "Finish" : "Next step"
    }

    private func sizeName(_ level: Int) -> String {
        [String(localized: "Small"), String(localized: "Medium"), String(localized: "Large"), String(localized: "Larger"),
         String(localized: "Extra large"), String(localized: "Huge")][level]
    }
}

/// Arrow keys and space on a hardware keyboard.
///
/// Deliberately not `onKeyPress`: that needs SwiftUI focus, which is dropped when requested before the focus system
/// exists (keyboard not seen yet) and is not given back after an alert or sheet closes. Key commands on the
/// controller that presents the whole view work no matter what has focus.
private struct StepKeys: UIViewControllerRepresentable {
    let move: (Int) -> Void

    func makeUIViewController(context: Context) -> StepKeyController { StepKeyController() }
    func updateUIViewController(_ controller: StepKeyController, context: Context) { controller.move = move }
}

private final class StepKeyController: UIViewController {
    var move: (Int) -> Void = { _ in }
    private weak var host: UIViewController?

    private lazy var commands: [UIKeyCommand] = [UIKeyCommand.inputRightArrow, UIKeyCommand.inputLeftArrow, " "].map {
        let command = UIKeyCommand(input: $0, modifierFlags: [], action: #selector(UIViewController.cookingStepKey))
        // Otherwise the focus system and the scroll views take the arrows first. Space stays with a focused button.
        command.wantsPriorityOverSystemBehavior = $0 != " "
        return command
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        var top: UIViewController = self
        while let parent = top.parent { top = parent }
        host = top
        commands.forEach(top.addKeyCommand)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        commands.forEach { host?.removeKeyCommand($0) }
    }
}

private extension UIViewController {
    /// The command's action is sent to the presenting controller, which finds the `StepKeyController` inside it.
    @objc func cookingStepKey(_ command: UIKeyCommand) {
        // Not while an alert or sheet covers the steps.
        guard presentedViewController == nil else { return }
        stepKeyController?.move(command.input == UIKeyCommand.inputLeftArrow ? -1 : 1)
    }

    var stepKeyController: StepKeyController? {
        self as? StepKeyController ?? children.lazy.compactMap(\.stepKeyController).first
    }
}

struct CloseButton: View {
    let action: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button { (action ?? { dismiss() })() } label: {
            Image(systemName: "xmark").font(.title3.weight(.semibold)).frame(width: 48, height: 48)
                .glassEffect(.regular.interactive(), in: .circle).foregroundStyle(.primary)
        }
        .buttonStyle(.plain).accessibilityLabel("Close")
    }
}

private struct ProgressTrack: View {
    let fraction: Double

    var body: some View {
        Capsule().fill(.quaternary).frame(height: 6)
            .overlay(alignment: .leading) {
                GeometryReader { Capsule().fill(Theme.accent).frame(width: max(6, $0.size.width * fraction)) }
            }
            .animation(.snappy, value: fraction)
            .accessibilityHidden(true)
    }
}
