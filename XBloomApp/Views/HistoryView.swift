import Charts
import SwiftData
import SwiftUI
import XBloomCore

struct HistoryView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var history: [StoredBrew] = []
    @State private var totalHistoryCount = 0
    @State private var didLoad = false

    private let pageSize = 50

    var body: some View {
        ZStack {
            StudioBackground()
            ScrollView {
                LazyVStack(spacing: 14) {
                    // One name for the screen: the tab, the navigation bar and
                    // this line used to read History, History and Brew journal.
                    HStack(alignment: .firstTextBaseline) {
                        Text("Every cup, stored on this iPhone")
                            .font(.subheadline)
                            .foregroundStyle(StudioTheme.muted)
                        Spacer(minLength: 10)
                        StatusPill(
                            title: totalHistoryCount == 1 ? "1 brew" : "\(totalHistoryCount) brews",
                            color: StudioTheme.accent,
                            systemImage: "clock.fill"
                        )
                    }
                    .padding(.bottom, 4)

                    ForEach(history) { brew in
                        NavigationLink {
                            BrewHistoryDetailView(brew: brew)
                        } label: {
                            historyCard(brew)
                        }
                        .buttonStyle(.plain)
                    }

                    if history.count < totalHistoryCount {
                        Button {
                            loadNextPage()
                        } label: {
                            Label("Load older brews", systemImage: "clock.arrow.circlepath")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(StudioTheme.panel, in: RoundedRectangle(cornerRadius: StudioTheme.Radius.control, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            if didLoad && history.isEmpty {
                ContentUnavailableView(
                    "No brew history",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Your machine brews will appear here.")
                )
            }
        }
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackground(StudioTheme.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar { MachineToolbar() }
        .onAppear { reloadFirstPage() }
    }

    private func historyCard(_ brew: StoredBrew) -> some View {
        let needsLegacyPayload = brew.brewStyleRaw == nil
            || brew.generatedByAI == nil
            || brew.wasSimulated == nil
        let legacyEntry = needsLegacyPayload ? brew.entry : nil
        let style = brew.indexedBrewStyle ?? legacyEntry?.recipeSnapshot?.brewStyle
        let isAI = brew.generatedByAI ?? legacyEntry?.recipeSnapshot?.generatedByAI ?? false
        let isSimulated = brew.wasSimulated ?? legacyEntry?.wasSimulated ?? false
        let servings = brew.servings ?? legacyEntry?.recipeSnapshot?.servings ?? 1

        return HStack(spacing: 15) {
            IconBadge(
                systemImage: isAI ? "sparkles" : "waveform.path.ecg",
                tint: StudioTheme.accent,
                size: 50
            )
            // Two badges beside the title left "Peach Clarity AI" as "Peach C…".
            // The name gets the line and the priority; the badges that are not
            // about identity move down to the facts line, where there is room.
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Text(brew.recipeName)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if isAI {
                        Text("AI")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(StudioTheme.accent, in: Capsule())
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(brew.beanName ?? brew.completedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if isSimulated {
                        // A simulation is not a cup of coffee. An outline, not
                        // a filled badge competing with AI, and no colour
                        // borrowed from something that means something else.
                        Text("SIM")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(StudioTheme.muted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .overlay { Capsule().stroke(StudioTheme.muted.opacity(0.6), lineWidth: 1) }
                            .fixedSize()
                    }
                    if let style {
                        Text("\(style == .iced ? "Iced" : "Hot") · \(servings) cup\(servings == 1 ? "" : "s")")
                            .foregroundStyle(style == .iced ? StudioTheme.iced : StudioTheme.crema)
                        Text("·")
                            .foregroundStyle(StudioTheme.muted)
                    }
                    Text(brew.completedAt.formatted(date: .abbreviated, time: .omitted))
                        .foregroundStyle(StudioTheme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // The chevron used to sit at the bottom of this column, which made
            // the column tall, pushed it wide, and truncated the recipe name
            // three characters in. It belongs beside the row, centred.
            VStack(alignment: .trailing, spacing: 4) {
                if let rating = brew.rating {
                    Label("\(rating)/5", systemImage: "star.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StudioTheme.crema)
                } else {
                    Text(formatDuration(brew.duration))
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(.primary)
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(StudioTheme.muted.opacity(0.7))
        }
        .studioCard()
    }

    private func reloadFirstPage() {
        do {
            totalHistoryCount = try modelContext.fetchCount(FetchDescriptor<StoredBrew>())
            var descriptor = FetchDescriptor<StoredBrew>(
                sortBy: [SortDescriptor(\StoredBrew.completedAt, order: .reverse)]
            )
            descriptor.fetchLimit = pageSize
            history = try modelContext.fetch(descriptor)
            didLoad = true
        } catch {
            didLoad = true
        }
    }

    private func loadNextPage() {
        do {
            var descriptor = FetchDescriptor<StoredBrew>(
                sortBy: [SortDescriptor(\StoredBrew.completedAt, order: .reverse)]
            )
            descriptor.fetchOffset = history.count
            descriptor.fetchLimit = pageSize
            history.append(contentsOf: try modelContext.fetch(descriptor))
        } catch {
            // Keep the already loaded page visible if an older page fails.
        }
    }
}

struct BrewHistoryDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(BrewSessionCoordinator.self) private var brewSession
    @State private var rebrewing = false
    @Environment(GeminiService.self) private var gemini
    @Environment(RecipeGenerationCoordinator.self) private var generation
    @Environment(\.selectedTab) private var selectedTab
    @Environment(\.dismiss) private var dismiss

    let brew: StoredBrew

    @State private var rating: Int
    @State private var selectedFeedback: Set<String>
    @State private var selectedGoals: Set<RecipeFlavorGoal>
    @State private var notes: String
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var confirmingDelete = false
    @State private var deleteError: String?
    @State private var enhancedRecipeID: UUID?
    @State private var fallbackRecipe: Recipe?
    @State private var fallbackBean: BeanProfile?
    @State private var loadedEnhancedRecipe: Recipe?
    @State private var telemetrySamples: [BrewSample]

    init(brew: StoredBrew) {
        self.brew = brew
        let entry = brew.entry
        _rating = State(initialValue: entry?.rating ?? 0)
        _selectedFeedback = State(initialValue: Set(entry?.feedbackTags ?? []))
        _selectedGoals = State(
            initialValue: Set(
                (entry?.enhancementGoals ?? []).compactMap(RecipeFlavorGoal.init(rawValue:))
            )
        )
        _notes = State(initialValue: entry?.notes ?? "")
        _enhancedRecipeID = State(initialValue: entry?.enhancedRecipeID)
        _telemetrySamples = State(initialValue: BrewGraphSmoother.smooth(entry?.samples ?? []))
    }

    private var entry: BrewHistoryEntry? { brew.entry }

    private var originalRecipe: Recipe? {
        if let snapshot = entry?.recipeSnapshot { return snapshot }
        return fallbackRecipe
    }

    private var telemetryWaterTarget: Double {
        if let totalWater = originalRecipe?.totalWater, totalWater > 0 {
            return Double(totalWater)
        }
        return max(1, entry?.water ?? 0)
    }

    private var telemetryWeightTarget: Double {
        if let recipe = originalRecipe {
            return recipe.expectedYield
        }
        return max(1, entry?.coffeeWeight ?? 1)
    }

    private var telemetryDuration: TimeInterval {
        max(1, max(brew.duration, telemetrySamples.last?.elapsed ?? 0))
    }

    private var telemetryTimelineEvents: [BrewTimelineEvent] {
        guard let recipe = originalRecipe else { return [] }
        // Saved samples are timestamped from the first pour, so the markers use
        // the same zero rather than the grinding-and-heating estimate.
        return Brewing.extractionEvents(recipe: recipe)
    }

    private var telemetryPourEvents: [BrewTimelineEvent] {
        telemetryTimelineEvents.filter { $0.kind == .pour }
    }

    private var telemetryJumpSamples: [BrewSample] {
        guard let raw = entry?.samples, raw.count > 1 else { return [] }
        return raw.enumerated().dropFirst().compactMap { index, sample in
            let previous = raw[index - 1]
            let delta = sample.coffeeWeight - previous.coffeeWeight
            let interval = sample.elapsed - previous.elapsed
            return delta > 8 && interval > 0 && interval < 3 ? sample : nil
        }
    }

    private var telemetryWaterJumpSamples: [BrewSample] {
        guard let raw = entry?.samples, raw.count > 1 else { return [] }
        let jumpThreshold = max(15, telemetryWaterTarget * 0.18)
        return raw.enumerated().dropFirst().compactMap { index, sample in
            let previous = raw[index - 1]
            let delta = sample.water - previous.water
            let interval = sample.elapsed - previous.elapsed
            return delta > jumpThreshold && interval > 0 && interval < 3 ? sample : nil
        }
    }

    private var originalBean: BeanProfile? {
        if let snapshot = entry?.beanSnapshot { return snapshot }
        return fallbackBean
    }

    private var enhancedRecipe: Recipe? {
        loadedEnhancedRecipe
    }

    private var canEnhance: Bool {
        originalRecipe != nil
            && originalBean != nil
            && rating > 0
            && (
                !selectedFeedback.isEmpty
                    || !selectedGoals.isEmpty
                    || !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
            && gemini.hasAPIKey
            && !generation.pending.contains(where: { $0.sourceBrewID == brew.id })
    }

    private let feedbackOptions = [
        "Too sour",
        "Too bitter",
        "Too weak",
        "Too strong",
        "Dry finish",
        "Flat or dull",
        "Not sweet enough",
        "Needs more clarity",
        "Needs more body",
        "Brewed too fast",
        "Brewed too slow",
        "Already close",
    ]

    var body: some View {
        ZStack {
            StudioBackground()
            ScrollView {
                LazyVStack(spacing: 18) {
                    resultHero
                    if entry?.recipeSnapshot != nil {
                        Button { rebrewing = true } label: {
                            Label("Brew again · exact saved recipe", systemImage: "arrow.clockwise")
                        }.buttonStyle(PrimaryActionButtonStyle())
                    }
                    resultMetrics
                    if entry?.outcome == .stopped {
                        Label("This brew was stopped early. Its measurements describe a partial extraction.",
                              systemImage: "stop.circle")
                            .font(.subheadline)
                            .foregroundStyle(StudioTheme.warning)
                    }

                    if let recipe = originalRecipe {
                        recipeContext(recipe)
                        enhancementStudio(recipe)
                    } else {
                        missingRecipeCard
                    }

                    if let enhancedRecipe {
                        enhancedRecipeCard(enhancedRecipe)
                    }

                    telemetryCard
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 34)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .sheet(isPresented: $rebrewing) {
            if let entry { RepeatBrewSheet(entry: entry) }
        }
        .navigationTitle(brew.recipeName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackground(StudioTheme.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Delete brew", systemImage: "trash", role: .destructive) {
                    confirmingDelete = true
                }
            }
        }
        .preferredColorScheme(.dark)
        .task(id: entry?.enhancedRecipeID) {
            enhancedRecipeID = entry?.enhancedRecipeID
            loadRelatedRecords()
        }
        .alert("Delete this brew?", isPresented: $confirmingDelete) {
            Button("Delete brew", role: .destructive) {
                do {
                    try LocalLibrary.delete(brew: brew, in: modelContext)
                    dismiss()
                } catch {
                    deleteError = error.localizedDescription
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let grams = entry?.refundableBeanGrams, grams > 0 {
                Text("This removes the history entry and returns \(grams.formatted(.number.precision(.fractionLength(0...2)))) g to the original bag if it’s still in your library.")
            } else {
                Text("This removes the history entry. The bean balance will stay the same.")
            }
        }
        .alert("Could not delete brew", isPresented: .constant(deleteError != nil)) {
            Button("OK") { deleteError = nil }
        } message: {
            Text(deleteError ?? "")
        }
        .alert("Could not enhance recipe", isPresented: .constant(errorMessage != nil)) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var resultHero: some View {
        StudioCard(accent: originalRecipe?.generatedByAI == true ? StudioTheme.accent : StudioTheme.crema) {
            HStack(spacing: 15) {
                Image(systemName: originalRecipe?.generatedByAI == true ? "sparkles" : "cup.and.saucer.fill")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(width: 58, height: 58)
                    .background(originalRecipe?.generatedByAI == true ? StudioTheme.accent : StudioTheme.crema, in: RoundedRectangle(cornerRadius: StudioTheme.Radius.tile))
                VStack(alignment: .leading, spacing: 5) {
                    Text(
                        entry?.wasSimulated == true
                            ? (originalRecipe?.generatedByAI == true ? "AI SIMULATION" : "SIMULATED BREW")
                            : (originalRecipe?.generatedByAI == true ? "AI BREW RECORD" : "BREW RECORD")
                    )
                        .font(.caption2.weight(.heavy))
                        .tracking(1.2)
                        .foregroundStyle(StudioTheme.accent)
                    Text(brew.recipeName)
                        .font(.title2.weight(.bold))
                    Text([entry?.beanName, brew.completedAt.formatted(date: .abbreviated, time: .shortened)]
                        .compactMap { $0 }
                        .joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(StudioTheme.muted)
                }
                Spacer()
            }
        }
    }

    /// Water poured and coffee collected live here rather than on the live brew
    /// screen. During a brew you are watching the pours; afterwards these are
    /// the two numbers that say how the cup actually came out, which is only
    /// meaningful against what the recipe asked for.
    private var resultMetrics: some View {
        HStack(spacing: 10) {
            MetricTile(
                title: "Duration",
                value: formatDuration(entry?.duration ?? brew.duration),
                icon: "timer",
                tint: StudioTheme.accent
            )
            MetricTile(
                title: "Water poured",
                value: "\(Int((entry?.water ?? 0).rounded()))",
                unit: "ml",
                icon: "drop.fill",
                tint: StudioTheme.water
            )
            MetricTile(
                title: "Cup yield",
                value: "\(String(format: "%.1f", entry?.coffeeWeight ?? 0))",
                unit: "g",
                icon: StudioSymbol.weight,
                tint: StudioTheme.mint
            )
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func recipeContext(_ recipe: Recipe) -> some View {
        StudioCard {
            VStack(alignment: .leading, spacing: 14) {
                StudioSectionTitle(title: "What you brewed", detail: styleTitle(recipe.brewStyle), icon: "doc.text.fill")
                if let bean = originalBean {
                    contextRow("Bean", value: bean.name, icon: StudioSymbol.bean)
                    contextRow("Origin", value: [bean.country, bean.process].filter { !$0.isEmpty }.joined(separator: " · "), icon: "globe")
                }
                contextRow("Cup", value: "\(recipe.servings ?? 1) cup\(recipe.servings == 1 ? "" : "s") · \(styleTitle(recipe.brewStyle))", icon: recipe.brewStyle == .iced ? "snowflake" : "flame.fill")
                contextRow("Recipe", value: "\(String(format: "%.1f", recipe.dose)) g · \(recipe.totalWater) ml · 1:\(String(format: "%.1f", recipe.ratio))", icon: "cup.and.saucer.fill")
                if let measured = entry?.measuredDose {
                    contextRow("Weighed dose", value: String(format: "%.1f g (%+.1f g)", measured, measured - recipe.dose), icon: StudioSymbol.weight)
                }
                contextRow("Grinder", value: recipe.useGrinder ? "\(recipe.grindSize) · \(recipe.rpm.rawValue) RPM" : "Off", icon: "circle.grid.cross.fill")
                contextRow("Pours", value: "\(recipe.pours.count) saved steps", icon: "drop.degreesign.fill")

                if let description = recipe.aiDescription, !description.isEmpty {
                    Text(description)
                        .font(.footnote)
                        .foregroundStyle(StudioTheme.muted)
                        .padding(.top, 2)
                }
            }
        }
    }

    private func enhancementStudio(_ recipe: Recipe) -> some View {
        StudioCard(accent: StudioTheme.accent) {
            VStack(alignment: .leading, spacing: 18) {
                StudioSectionTitle(title: "Enhance this recipe", detail: "Gemini", icon: "wand.and.sparkles")
                Text("The bean, \(styleTitle(recipe.brewStyle).lowercased()), cups, original settings, and measured brew are already attached. Describe what happened, then combine the goals you want in the improved cup.")
                    .font(.subheadline)
                    .foregroundStyle(StudioTheme.muted)

                VStack(alignment: .leading, spacing: 10) {
                    Text("How was this cup?")
                        .font(.headline)
                    HStack(spacing: 8) {
                        ForEach(1...5, id: \.self) { value in
                            Button {
                                rating = value
                            } label: {
                                Image(systemName: value <= rating ? "star.fill" : "star")
                                    .font(.title2.weight(.semibold))
                                    .foregroundStyle(value <= rating ? StudioTheme.crema : StudioTheme.muted)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 48)
                                    .background(
                                        value == rating ? StudioTheme.crema.opacity(0.13) : StudioTheme.raised,
                                        in: RoundedRectangle(cornerRadius: StudioTheme.Radius.control)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(value) out of 5")
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("What should change?")
                        .font(.headline)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(feedbackOptions.prefix(6), id: \.self) { feedbackChip($0) }
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(feedbackOptions.suffix(from: 6), id: \.self) { feedbackChip($0) }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("What should the new cup aim for?")
                        .font(.headline)
                    Text("Choose as many compatible goals as you want.")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.muted)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(RecipeFlavorGoal.allCases.prefix(6))) { goal in
                                StudioFlavorGoalChip(
                                    goal: goal,
                                    selected: selectedGoals.contains(goal)
                                ) {
                                    selectedGoals = RecipeFlavorGoal.toggling(goal, in: selectedGoals)
                                }
                            }
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(RecipeFlavorGoal.allCases.suffix(from: 6))) { goal in
                                StudioFlavorGoalChip(
                                    goal: goal,
                                    selected: selectedGoals.contains(goal)
                                ) {
                                    selectedGoals = RecipeFlavorGoal.toggling(goal, in: selectedGoals)
                                }
                            }
                        }
                    }
                    Label(
                        "Direct opposites replace each other: Bright ↔ Low acidity, Tea-like ↔ Full body.",
                        systemImage: "arrow.left.arrow.right"
                    )
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(StudioTheme.muted)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Label("Your tasting note", systemImage: "text.quote")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StudioTheme.muted)
                    TextField(
                        "Example: floral aroma was good, but the finish became dry and thin.",
                        text: $notes,
                        axis: .vertical
                    )
                    .lineLimit(3...6)
                    .padding(14)
                    .background(StudioTheme.raised, in: RoundedRectangle(cornerRadius: StudioTheme.Radius.control))
                }

                if !gemini.hasAPIKey {
                    Label("Sign in under Account & AI to enhance this recipe. You can save feedback without signing in.", systemImage: "key.fill")
                        .font(.footnote)
                        .foregroundStyle(StudioTheme.warning)
                }
                if let statusMessage {
                    Label(statusMessage, systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(StudioTheme.mint)
                }

                HStack(spacing: 10) {
                    Button {
                        saveFeedback()
                    } label: {
                        Label("Save feedback", systemImage: "square.and.arrow.down")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(StudioTheme.raised, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(rating == 0)

                    Button {
                        enhance(recipe)
                    } label: {
                        Label("Enhance", systemImage: "star.bubble.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(StudioTheme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canEnhance)
                    .opacity(canEnhance ? 1 : 0.45)
                }
            }
        }
    }

    private var missingRecipeCard: some View {
        StudioCard(accent: StudioTheme.warning) {
            Label(
                "This older history entry does not contain a recipe snapshot, and its original recipe is no longer in the library.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.subheadline)
            .foregroundStyle(StudioTheme.warning)
        }
    }

    @ViewBuilder
    private func enhancedRecipeCard(_ recipe: Recipe) -> some View {
        StudioCard(accent: StudioTheme.mint) {
            VStack(alignment: .leading, spacing: 12) {
                StudioSectionTitle(title: "Enhanced recipe saved", detail: "New recipe", icon: "checkmark.seal.fill")
                Text(recipe.name)
                    .font(.title3.weight(.bold))
                Text(recipe.aiDescription ?? "Gemini created a new version from this brew feedback.")
                    .font(.subheadline)
                    .foregroundStyle(StudioTheme.muted)
                Label("The original recipe remains unchanged. Find this version in Recipes and Brew.", systemImage: "link")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudioTheme.mint)
            }
        }
    }

    @ViewBuilder
    private var telemetryCard: some View {
        if let entry, !entry.samples.isEmpty {
            StudioCard(accent: StudioTheme.mint) {
                VStack(alignment: .leading, spacing: 12) {
                    StudioSectionTitle(
                        title: "Extraction record",
                        detail: "\(entry.samples.count) readings",
                        icon: "chart.xyaxis.line"
                    )

                    Chart {
                        ForEach(telemetrySamples, id: \.elapsed) { sample in
                            LineMark(
                                x: .value("Seconds", sample.elapsed),
                                y: .value("Water progress", min(100, sample.water / telemetryWaterTarget * 100)),
                                series: .value("Metric", "Water")
                            )
                            .interpolationMethod(.monotone)
                            .foregroundStyle(StudioTheme.water)
                            .lineStyle(StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round))

                            LineMark(
                                x: .value("Seconds", sample.elapsed),
                                y: .value("Cup yield progress", min(100, sample.coffeeWeight / telemetryWeightTarget * 100)),
                                series: .value("Metric", "Cup yield")
                            )
                            .interpolationMethod(.monotone)
                            .foregroundStyle(StudioTheme.mint)
                            .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [7, 5]))
                        }

                        RuleMark(y: .value("Target", 100))
                            .foregroundStyle(.white.opacity(0.28))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))

                        ForEach(telemetryTimelineEvents) { event in
                            RuleMark(x: .value("Recipe event", event.elapsed))
                                .foregroundStyle(
                                    event.kind == .pour
                                        ? StudioTheme.accent.opacity(0.5)
                                        : .white.opacity(0.13)
                                )
                                .lineStyle(
                                    StrokeStyle(
                                        lineWidth: event.kind == .pour ? 1.4 : 1,
                                        dash: event.kind == .pour ? [] : [2, 4]
                                    )
                                )
                                .annotation(position: .top, alignment: .leading) {
                                    if event.kind == .pour {
                                        Text(event.title)
                                            .font(.system(size: 8, weight: .bold, design: .rounded))
                                            .foregroundStyle(StudioTheme.accent)
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 2)
                                            .background(StudioTheme.panel.opacity(0.92), in: Capsule())
                                    }
                                }
                        }

                        ForEach(telemetryJumpSamples, id: \.elapsed) { sample in
                            PointMark(
                                x: .value("Weight jump time", sample.elapsed),
                                y: .value("Weight jump", min(100, sample.coffeeWeight / telemetryWeightTarget * 100))
                            )
                            .symbolSize(42)
                            .foregroundStyle(StudioTheme.warning)
                        }

                        ForEach(telemetryWaterJumpSamples, id: \.elapsed) { sample in
                            PointMark(
                                x: .value("Water jump time", sample.elapsed),
                                y: .value("Water jump", min(100, sample.water / telemetryWaterTarget * 100))
                            )
                            .symbolSize(42)
                            .foregroundStyle(StudioTheme.warning)
                        }
                    }
                    .frame(height: 230)
                    .chartXScale(domain: 0...telemetryDuration)
                    .chartYScale(domain: 0...100)
                    .chartYAxis {
                        AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { value in
                            AxisGridLine().foregroundStyle(.white.opacity(0.08))
                            AxisValueLabel {
                                if let percent = value.as(Int.self) {
                                    Text("\(percent)%")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(StudioTheme.muted)
                                }
                            }
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { value in
                            AxisGridLine().foregroundStyle(.white.opacity(0.05))
                            AxisValueLabel {
                                if let seconds = value.as(Double.self) {
                                    Text(formatDuration(seconds))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(StudioTheme.muted)
                                }
                            }
                        }
                    }
                    .chartPlotStyle { plot in
                        plot
                            .background(.black.opacity(0.16))
                            .clipShape(RoundedRectangle(cornerRadius: StudioTheme.Radius.control, style: .continuous))
                    }

                    HStack(spacing: 10) {
                        telemetryLegend(
                            title: "Water",
                            value: "\(Int(entry.water.rounded())) / \(Int(telemetryWaterTarget.rounded())) ml",
                            tint: StudioTheme.water,
                            dashed: false
                        )
                        telemetryLegend(
                            title: "Cup yield",
                            value: "\(Int(entry.coffeeWeight.rounded())) g",
                            tint: StudioTheme.mint,
                            dashed: true
                        )
                    }

                    HStack(spacing: 12) {
                        Label("Pour start", systemImage: "line.diagonal")
                            .foregroundStyle(StudioTheme.accent)
                        Label("Rest", systemImage: "ellipsis")
                            .foregroundStyle(StudioTheme.muted)
                        if !telemetryJumpSamples.isEmpty || !telemetryWaterJumpSamples.isEmpty {
                            Label("Invalid jump", systemImage: "circle.fill")
                                .foregroundStyle(StudioTheme.warning)
                        }
                    }
                    .font(.caption2.weight(.semibold))

                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 7), count: 3),
                        spacing: 7
                    ) {
                        ForEach(telemetryPourEvents) { event in
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(StudioTheme.accent)
                                    .frame(width: 6, height: 6)
                                Text(event.title)
                                    .fontWeight(.bold)
                                    .layoutPriority(1)
                                Text(formatDuration(event.elapsed))
                                    .foregroundStyle(StudioTheme.muted)
                            }
                            .font(.caption2.monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background(StudioTheme.raised, in: Capsule())
                        }
                    }

                    if !telemetryJumpSamples.isEmpty || !telemetryWaterJumpSamples.isEmpty {
                        Label(
                            "This record contains an abrupt machine reading marked in orange. Recipe targets remain accurate; the original saved reading is preserved.",
                            systemImage: "waveform.path.ecg"
                        )
                        .font(.caption)
                        .foregroundStyle(StudioTheme.warning)
                    }
                }
            }
        }
    }

    private func telemetryLegend(
        title: String,
        value: String,
        tint: Color,
        dashed: Bool
    ) -> some View {
        HStack(spacing: 9) {
            Capsule()
                .fill(tint)
                .frame(width: 18, height: dashed ? 3 : 4)
                .overlay {
                    if dashed {
                        Capsule()
                            .stroke(StudioTheme.panel, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(StudioTheme.muted)
                Text(value)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .padding(10)
        .background(StudioTheme.raised, in: RoundedRectangle(cornerRadius: StudioTheme.Radius.chip, style: .continuous))
    }

    private func feedbackChip(_ title: String) -> some View {
        let selected = selectedFeedback.contains(title)
        return Button {
            if selected {
                selectedFeedback.remove(title)
            } else {
                selectedFeedback.insert(title)
            }
        } label: {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(selected ? .black : .white.opacity(0.72))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(selected ? StudioTheme.accent : StudioTheme.raised, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func contextRow(_ title: String, value: String, icon: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .foregroundStyle(StudioTheme.accent)
                .frame(width: 28)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(StudioTheme.muted)
            Spacer()
            Text(value.isEmpty ? "Not recorded" : value)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.trailing)
        }
    }

    @discardableResult
    private func saveFeedback() -> Bool {
        guard var value = entry else { return false }
        value.rating = rating == 0 ? nil : rating
        value.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        value.feedbackTags = selectedFeedback.sorted()
        value.enhancementGoals = selectedGoals.map(\.rawValue).sorted()
        brew.update(with: value)
        do {
            try modelContext.save()
            statusMessage = "Feedback saved to this brew."
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @MainActor
    private func enhance(_ original: Recipe) {
        guard let bean = originalBean, canEnhance, saveFeedback(), let entry else { return }
        generation.clearLastCompleted()
        guard generation.startEnhancement(
            original: original, bean: bean, brew: entry, rating: rating,
            feedbackTags: selectedFeedback.sorted(),
            goals: selectedGoals.map(\.rawValue).sorted(),
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines), context: modelContext
        ) != nil else {
            errorMessage = generation.lastError
            return
        }
        selectedTab?.wrappedValue = 1
        dismiss()
        if brewSession.presentation?.id == brew.id { brewSession.dismiss() }
    }

    private func loadRelatedRecords() {
        if entry?.recipeSnapshot == nil, let id = entry?.recipeID {
            var descriptor = FetchDescriptor<StoredRecipe>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            fallbackRecipe = try? modelContext.fetch(descriptor).first?.recipe
        }
        if entry?.beanSnapshot == nil, let id = entry?.beanID {
            var descriptor = FetchDescriptor<StoredBean>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            fallbackBean = try? modelContext.fetch(descriptor).first?.profile
        }
        if let id = enhancedRecipeID {
            var descriptor = FetchDescriptor<StoredRecipe>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            loadedEnhancedRecipe = try? modelContext.fetch(descriptor).first?.recipe
        } else {
            loadedEnhancedRecipe = nil
        }
    }
}

private func styleTitle(_ style: BrewStyle) -> String {
    style == .iced ? "Iced pour-over" : "Hot pour-over"
}

private func formatDuration(_ duration: TimeInterval) -> String {
    let totalSeconds = max(0, Int(duration.rounded()))
    return String(format: "%02d:%02d", totalSeconds / 60, totalSeconds % 60)
}
