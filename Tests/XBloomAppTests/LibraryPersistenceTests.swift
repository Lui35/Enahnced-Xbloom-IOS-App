import Foundation
import SwiftData
import Testing
import XBloomCore
@testable import xBloom

@MainActor
func testContainer() throws -> ModelContainer {
    try ModelContainer(
        for: StoredBean.self, StoredRecipe.self, StoredBrew.self,
        StoredMaintenanceEvent.self, CloudSyncMetadata.self, StoredRecipeJobReceipt.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
}

@Suite(.serialized)
@MainActor
struct LibraryPersistenceTests {
    @Test func waterTankApprovalOnlyAppliesToTheRequestedBrew() throws {
        let suite = "water-tank-approval-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = BrewSessionCoordinator(defaults: defaults)
        let recipe = RecipeLibrary.defaults[0]

        session.present(recipe: recipe, mode: .live, waterTankChecked: true)
        #expect(session.waterTankChecked)
        #expect(session.presentation?.recipe == recipe)
        #expect(session.presentation?.startedAt == nil)
        session.dismiss()
        session.present(recipe: recipe, mode: .live)
        #expect(!session.waterTankChecked)
    }

    @Test(arguments: [16.1, 17.2])
    func weighingOnlyChangesBrewRecordsAndInventory(measured: Double) throws {
        let suite = "weighed-dose-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = BrewSessionCoordinator(defaults: defaults)
        var recipe = RecipeLibrary.defaults[0]
        recipe.dose = 16
        recipe.grindSize = 52
        recipe.useGrinder = true
        let direct = try XBloomProtocol.brewSequence(for: recipe)
        session.present(recipe: recipe, mode: .live, measuredDose: measured, waterTankChecked: true)
        let data = try JSONEncoder().encode(#require(session.presentation))
        let restored = try JSONDecoder().decode(BrewSessionCoordinator.Presentation.self, from: data)
        #expect(try XBloomProtocol.brewSequence(for: restored.recipe) == direct)
        #expect(restored.measuredDose == measured)

        let container = try testContainer()
        let context = container.mainContext
        let bean = StoredBean(profile: BeanProfile(name: "Bag", initialWeightGrams: 100, remainingWeightGrams: 100))
        context.insert(bean)
        try LocalLibrary.recordCompletedBrew(
            recipe: restored.recipe, measuredDose: restored.measuredDose, bean: bean,
            startedAt: Date(), telemetry: XBloomTelemetry(), samples: [], beansWereUsed: true, in: context
        )
        let stored = try #require(context.fetch(FetchDescriptor<StoredBrew>()).first)
        let entry = try #require(stored.entry)
        #expect(entry.recipeSnapshot?.dose == 16)
        #expect(entry.measuredDose == measured)
        #expect(bean.remainingWeightGrams == 100 - measured)
        try LocalLibrary.delete(brew: stored, in: context)
        #expect(bean.remainingWeightGrams == 100)
        session.dismiss()
        session.present(recipe: recipe, mode: .live)
        #expect(session.presentation?.measuredDose == nil)
    }

    @Test func failedRecipeInsertCanBeRetriedWithoutLeavingAPhantomRecord() throws {
        struct SaveFailure: Error {}
        let container = try testContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        var draft = RecipeLibrary.defaults[0]
        draft.id = UUID()
        draft.name = "Unsaved draft"

        #expect(throws: SaveFailure.self) {
            try LocalLibrary.saveRecipe(draft, in: context, save: { _ in throw SaveFailure() })
        }
        try context.save()
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<StoredRecipe>()) == 0)

        try LocalLibrary.saveRecipe(draft, in: context)
        let saved = try ModelContext(container).fetch(FetchDescriptor<StoredRecipe>())
        #expect(saved.count == 1)
        #expect(saved.first?.recipe == draft)
    }

    @Test func failedRecipeEditRestoresTheOriginalAndItsSyncTimestamp() throws {
        struct SaveFailure: Error {}
        let container = try testContainer()
        let context = container.mainContext
        let original = RecipeLibrary.defaults[0]
        let stored = try LocalLibrary.saveRecipe(original, in: context)
        let originalDate = stored.updatedAt
        var edited = original
        edited.name = "Failed edit"
        edited.beanID = UUID()
        #expect(throws: SaveFailure.self) {
            try LocalLibrary.saveRecipe(edited, replacing: stored, in: context, save: { _ in throw SaveFailure() })
        }
        #expect(stored.recipe == original)
        #expect(stored.updatedAt == originalDate)
        try context.save()
        let reloaded = try #require(ModelContext(container).fetch(FetchDescriptor<StoredRecipe>()).first)
        #expect(reloaded.recipe == original)
        #expect(reloaded.updatedAt == originalDate)
        try LocalLibrary.saveRecipe(edited, replacing: stored, in: context)
        #expect(stored.recipe == edited)
    }

    @Test func quickFeedbackUpdatesExistingBrewWithoutChangingUsageOrLineage() throws {
        let container = try testContainer()
        let context = container.mainContext
        let recipe = RecipeLibrary.defaults[0]
        let enhancedID = UUID()
        let original = BrewHistoryEntry(recipeID: recipe.id, recipeName: recipe.name,
            beanID: nil, beanName: nil, duration: 120, water: 250, coffeeWeight: 220,
            steps: recipe.pours.count, recipeSnapshot: recipe,
            enhancementGoals: ["More sweetness"], enhancedRecipeID: enhancedID)
        let stored = StoredBrew(entry: original)
        context.insert(stored)
        try context.save()
        try LocalLibrary.saveFeedback(for: stored, rating: 4, tags: ["Already close"], notes: "  Sweet cup  ", in: context)
        let reader = ModelContext(container)
        let saved = try #require(reader.fetch(FetchDescriptor<StoredBrew>()).first?.entry)
        #expect(try reader.fetchCount(FetchDescriptor<StoredBrew>()) == 1)
        #expect(saved.rating == 4)
        #expect(saved.notes == "Sweet cup")
        #expect(saved.feedbackTags == ["Already close"])
        #expect(saved.enhancedRecipeID == enhancedID)
        #expect(saved.enhancementGoals == original.enhancementGoals)
        #expect(saved.recipeSnapshot == recipe)
    }

    @Test func favoriteSurvivesStoredRecipeReload() throws {
        let container = try testContainer()
        var recipe = RecipeLibrary.defaults[0]
        recipe.isFavorite = true
        container.mainContext.insert(StoredRecipe(recipe: recipe))
        try container.mainContext.save()
        let restored = try ModelContext(container).fetch(FetchDescriptor<StoredRecipe>()).first?.recipe
        #expect(restored?.isFavorite == true)
        #expect(restored?.id == recipe.id)
    }

    @Test func deletingARecipeKeepsUsageFeedbackAndTheOriginalSnapshot() throws {
        let container = try testContainer()
        let context = container.mainContext
        let bean = StoredBean(profile: BeanProfile(name: "Coffee", remainingWeightGrams: 200))
        context.insert(bean)
        var original = RecipeLibrary.defaults[0]
        original.beanID = bean.id
        original.dose = 18
        original.useGrinder = true
        var edited = original
        edited.dose = 25 // Editing the library must not rewrite historical usage.
        let storedRecipe = StoredRecipe(recipe: edited)
        context.insert(storedRecipe)
        let serviceDate = Date(timeIntervalSince1970: 1_000)
        let service = StoredMaintenanceEvent(task: .grinderTablets, performedAt: serviceDate)
        context.insert(service)
        for offset in [0.0, 100, 200] {
            context.insert(StoredBrew(entry: BrewHistoryEntry(recipeID: original.id, recipeName: original.name,
                beanID: bean.id, beanName: bean.name, completedAt: serviceDate.addingTimeInterval(offset),
                duration: 120, water: 270, coffeeWeight: 240, steps: original.pours.count,
                rating: 4, notes: "Keep this feedback", recipeSnapshot: original, beanSnapshot: bean.profile)))
        }
        try context.save()
        try LocalLibrary.delete(recipe: storedRecipe, in: context)
        let reader = ModelContext(container)
        #expect(try reader.fetchCount(FetchDescriptor<StoredRecipe>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<StoredBean>()) == 1)
        #expect(try reader.fetchCount(FetchDescriptor<StoredMaintenanceEvent>()) == 1)
        let entries = try reader.fetch(FetchDescriptor<StoredBrew>()).compactMap(\.entry)
        #expect(entries.count == 3)
        #expect(entries.allSatisfy { $0.rating == 4 && $0.notes == "Keep this feedback" && $0.recipeSnapshot?.dose == 18 })
        let usage = Maintenance.usage(brews: entries, servicedAt: serviceDate)
        #expect(usage.brews == 2)
        #expect(usage.groundGrams == 36)
    }

    @Test func deletingABagAndItsRecipesDoesNotResetDueMaintenance() throws {
        let container = try testContainer()
        let context = container.mainContext
        let bean = StoredBean(profile: BeanProfile(name: "Finished bag"))
        let other = StoredBean(profile: BeanProfile(name: "Keep this bag"))
        context.insert(bean)
        context.insert(other)
        var recipe = RecipeLibrary.defaults[0]
        recipe.beanID = bean.id
        recipe.dose = 18
        recipe.useGrinder = true
        context.insert(StoredRecipe(recipe: recipe))
        var anotherRecipe = RecipeLibrary.defaults[0]
        anotherRecipe.id = UUID()
        anotherRecipe.beanID = other.id
        context.insert(StoredRecipe(recipe: anotherRecipe))
        for _ in 0..<60 {
            context.insert(StoredBrew(entry: BrewHistoryEntry(recipeID: recipe.id, recipeName: recipe.name,
                beanID: bean.id, beanName: bean.name, duration: 120, water: 270, coffeeWeight: 240,
                steps: recipe.pours.count, recipeSnapshot: recipe, beanSnapshot: bean.profile)))
        }
        try context.save()
        try LocalLibrary.delete(bean: bean, in: context)
        let reader = ModelContext(container)
        #expect(try reader.fetch(FetchDescriptor<StoredBean>()).map(\.id) == [other.id])
        #expect(try reader.fetch(FetchDescriptor<StoredRecipe>()).map(\.id) == [anotherRecipe.id])
        let entries = try reader.fetch(FetchDescriptor<StoredBrew>()).compactMap(\.entry)
        let usage = Maintenance.usage(brews: entries, servicedAt: nil)
        #expect(usage.brews == 60)
        #expect(usage.groundGrams == 1_080)
        #expect(Maintenance.status(.grinderTablets, usage: usage).isDue)
        #expect(entries.allSatisfy { $0.beanSnapshot?.name == "Finished bag" })
    }

    @Test func deletionPreservesAvailableDetailsForLegacyHistory() throws {
        let container = try testContainer()
        let context = container.mainContext
        let bean = StoredBean(profile: BeanProfile(name: "Legacy coffee"))
        context.insert(bean)
        var recipe = RecipeLibrary.defaults[0]
        recipe.beanID = bean.id
        context.insert(StoredRecipe(recipe: recipe))
        let entry = BrewHistoryEntry(recipeID: recipe.id, recipeName: recipe.name,
            beanID: bean.id, beanName: bean.name, completedAt: Date(timeIntervalSince1970: 1_000),
            duration: 120, water: 270, coffeeWeight: 240, steps: recipe.pours.count, notes: "Older record")
        context.insert(StoredBrew(entry: entry))
        try context.save()
        try LocalLibrary.delete(bean: bean, in: context)
        let saved = try #require(context.fetch(FetchDescriptor<StoredBrew>()).first?.entry)
        #expect(saved.recipeSnapshot?.id == recipe.id)
        #expect(saved.beanSnapshot?.name == "Legacy coffee")
        #expect(saved.completedAt == entry.completedAt)
        #expect(saved.notes == "Older record")
    }

    @Test func previewsLeaveInventoryAndHistoryUntouched() throws {
        let container = try testContainer()
        let context = container.mainContext
        let bean = StoredBean(profile: BeanProfile(name: "Test", initialWeightGrams: 250, remainingWeightGrams: 250))
        context.insert(bean)
        try context.save()
        try LocalLibrary.recordCompletedBrew(
            recipe: RecipeLibrary.defaults[0], bean: bean, startedAt: Date(),
            telemetry: XBloomTelemetry(), samples: [], wasSimulated: true, beansWereUsed: true, in: context
        )
        #expect(bean.remainingWeightGrams == 250)
        #expect(try context.fetchCount(FetchDescriptor<StoredBrew>()) == 0)
    }

    @Test func telemetryCompactionPreservesLifetimeUsageAndFeedback() throws {
        let container = try testContainer()
        let context = container.mainContext
        let now = Date()
        var recipe = RecipeLibrary.defaults[0]
        recipe.dose = 18
        recipe.useGrinder = true
        for day in 0..<301 {
            context.insert(StoredBrew(entry: BrewHistoryEntry(
                recipeID: recipe.id, recipeName: recipe.name, beanID: nil, beanName: nil,
                completedAt: now.addingTimeInterval(-Double(day) * 86_400), duration: 120,
                water: 270, coffeeWeight: 240, steps: recipe.pours.count, rating: 4,
                notes: "Keep this feedback", samples: [BrewSample(elapsed: 1, water: 1, coffeeWeight: 1, temperature: nil)],
                recipeSnapshot: recipe
            )))
        }
        try context.save()
        #expect(try LocalLibrary.compactHistory(in: context) == 281)
        let entries = try context.fetch(FetchDescriptor<StoredBrew>()).compactMap(\.entry)
        #expect(entries.count == 301)
        #expect(entries.filter { !$0.samples.isEmpty }.count == 20)
        #expect(entries.allSatisfy { $0.notes == "Keep this feedback" && $0.rating == 4 && $0.recipeSnapshot != nil })
        let usage = Maintenance.usage(brews: entries, servicedAt: nil, now: now)
        #expect(usage.brews == 301)
        #expect(usage.groundGrams == 5_418)
        #expect(Maintenance.status(.grinderTablets, usage: usage, now: now).isDue)
        #expect(Maintenance.status(.descale, usage: usage, now: now).isDue)
        #expect(try LocalLibrary.compactHistory(in: context) == 0)
    }

    @Test func repeatedCompletionDebitsInventoryOnlyOnce() throws {
        let container = try testContainer()
        let context = container.mainContext
        let bean = StoredBean(profile: BeanProfile(name: "Test", initialWeightGrams: 250, remainingWeightGrams: 250))
        context.insert(bean)
        let recipe = RecipeLibrary.defaults[0]
        let id = UUID()
        for _ in 0..<2 {
            try LocalLibrary.recordCompletedBrew(id: id, recipe: recipe, bean: bean,
                startedAt: Date(), telemetry: XBloomTelemetry(), samples: [], beansWereUsed: true, in: context)
        }
        #expect(bean.remainingWeightGrams == 250 - recipe.dose)
        #expect(try context.fetchCount(FetchDescriptor<StoredBrew>()) == 1)
    }

    @Test(arguments: [false, true])
    func deletingStoppedBrewRestoresOnlyWhatWasDeducted(beansWereUsed: Bool) throws {
        let container = try testContainer()
        let context = container.mainContext
        let bean = StoredBean(profile: BeanProfile(name: "Test", initialWeightGrams: 250, remainingWeightGrams: 7))
        context.insert(bean)
        try context.save()
        var recipe = RecipeLibrary.defaults[0]
        recipe.dose = 18
        recipe.beanID = bean.id

        try LocalLibrary.recordCompletedBrew(recipe: recipe, bean: bean, startedAt: Date(),
            telemetry: XBloomTelemetry(), samples: [], outcome: .stopped,
            beansWereUsed: beansWereUsed, in: context)
        let brew = try #require(context.fetch(FetchDescriptor<StoredBrew>()).first)
        #expect(brew.entry?.refundableBeanGrams == (beansWereUsed ? 7 : 0))
        #expect(bean.remainingWeightGrams == (beansWereUsed ? 0 : 7))
        try LocalLibrary.delete(brew: brew, in: context)
        #expect(try context.fetchCount(FetchDescriptor<StoredBrew>()) == 0)
        #expect(bean.remainingWeightGrams == 7)
    }
}

@Suite(.serialized)
@MainActor
struct CloudRecipeRestoreTests {
    @Test func newAccountKeepsGuestRecipesForItsFirstUpload() throws {
        let container = try testContainer()
        let context = container.mainContext
        let user = UUID()
        let metadata = CloudSyncMetadata(userID: user)
        context.insert(metadata)
        var recipe = RecipeLibrary.defaults[0]
        recipe.name = "My guest recipe"
        context.insert(StoredRecipe(recipe: recipe))
        try context.save()
        try LocalLibrary.restoreCloudRecipes([], replacingIDs: [recipe.id],
            userID: user, metadata: metadata, in: context, preserveLocalRecipes: true)
        #expect(try context.fetchCount(FetchDescriptor<StoredRecipe>()) == 1)
        #expect(try context.fetch(FetchDescriptor<StoredRecipe>()).first?.recipe == recipe)
        #expect(metadata.knownIDs(for: .recipe).isEmpty)
        #expect(metadata.recipeLibraryAccountID == user.uuidString)
    }

    @Test func sharedRecipeImportCannotOverwriteAnExistingRecipe() throws {
        let container = try testContainer()
        let context = container.mainContext
        var original = RecipeLibrary.defaults[0]
        original.beanID = UUID()
        original.isFavorite = true
        context.insert(StoredRecipe(recipe: original))
        try context.save()
        var incoming = original
        incoming.name = "Shared variation"
        let first = try LocalLibrary.importSharedRecipe(incoming, in: context)
        let second = try LocalLibrary.importSharedRecipe(incoming, in: context)
        #expect(first.id != original.id)
        #expect(first.id != second.id)
        #expect(first.recipe?.beanID == nil)
        #expect(first.recipe?.isFavorite == nil)
        let restored = try ModelContext(container).fetch(FetchDescriptor<StoredRecipe>())
        #expect(restored.count == 3)
        #expect(restored.first(where: { $0.id == original.id })?.recipe == original)
    }

    @Test func unsafeSharedRecipeIsNotInserted() throws {
        let container = try testContainer()
        var recipe = RecipeLibrary.defaults[0]
        recipe.pours[0].volume = Int.max
        #expect(throws: (any Error).self) {
            try LocalLibrary.importSharedRecipe(recipe, in: container.mainContext)
        }
        #expect(try container.mainContext.fetchCount(FetchDescriptor<StoredRecipe>()) == 0)
    }

    @Test func cloudLibraryReplacesSamplesAndWinsOverNewerLocalCopy() throws {
        let container = try testContainer()
        let context = container.mainContext
        let user = UUID()
        let metadata = CloudSyncMetadata(userID: user)
        context.insert(metadata)
        let sample = StoredRecipe(recipe: RecipeLibrary.defaults[0])
        context.insert(sample)
        var cloudRecipe = RecipeLibrary.defaults[1]
        cloudRecipe.name = "Cloud favorite"
        cloudRecipe.isFavorite = true
        let local = StoredRecipe(recipe: cloudRecipe)
        var localRecipe = cloudRecipe
        localRecipe.name = "Local copy"
        local.update(with: localRecipe)
        context.insert(local)
        try context.save()
        let remoteDate = Date(timeIntervalSince1970: 1_700_000_000)
        try LocalLibrary.restoreCloudRecipes([(cloudRecipe, remoteDate)],
            replacingIDs: [sample.id, local.id], userID: user, metadata: metadata, in: context)
        let recipes = try context.fetch(FetchDescriptor<StoredRecipe>())
        #expect(recipes.count == 1)
        #expect(recipes.first?.recipe?.name == "Cloud favorite")
        #expect(recipes.first?.recipe?.isFavorite == true)
        #expect(recipes.first?.updatedAt == remoteDate)
        #expect(metadata.knownIDs(for: .recipe) == [cloudRecipe.id])
        #expect(metadata.recipeLibraryAccountID == user.uuidString)
    }

    @Test func emptyCloudLibraryStaysEmptyAndDoesNotUploadStarterDeletions() throws {
        let container = try testContainer()
        let context = container.mainContext
        let user = UUID()
        let metadata = CloudSyncMetadata(userID: user)
        context.insert(metadata)
        let sample = StoredRecipe(recipe: RecipeLibrary.defaults[0])
        context.insert(sample)
        metadata.setKnownIDs([sample.id], for: .recipe)
        try context.save()
        try LocalLibrary.restoreCloudRecipes([], replacingIDs: [sample.id],
            userID: user, metadata: metadata, in: context)
        #expect(try context.fetchCount(FetchDescriptor<StoredRecipe>()) == 0)
        #expect(metadata.knownIDs(for: .recipe).isEmpty)
        #expect(metadata.recipeLibraryAccountID == user.uuidString)
        try LocalLibrary.seedIfNeeded(in: context)
        #expect(try context.fetchCount(FetchDescriptor<StoredRecipe>()) == 0)
    }

    @Test func recipeCreatedDuringCloudDownloadSurvivesRestore() throws {
        let container = try testContainer()
        let context = container.mainContext
        let user = UUID()
        let metadata = CloudSyncMetadata(userID: user)
        context.insert(metadata)
        let sample = StoredRecipe(recipe: RecipeLibrary.defaults[0])
        context.insert(sample)
        let startIDs: Set<UUID> = [sample.id]
        var draft = RecipeLibrary.defaults[1]
        draft.id = UUID()
        draft.name = "Just designed"
        context.insert(StoredRecipe(recipe: draft))
        try context.save()
        try LocalLibrary.restoreCloudRecipes([], replacingIDs: startIDs,
            userID: user, metadata: metadata, in: context)
        let recipes = try context.fetch(FetchDescriptor<StoredRecipe>())
        #expect(recipes.map(\.id) == [draft.id])
        #expect(metadata.knownIDs(for: .recipe).isEmpty) // New work still needs uploading.
    }

    @Test func failedRestoreSaveKeepsLocalRecipesAndDoesNotMarkRestored() throws {
        struct SaveFailure: Error {}
        let container = try testContainer()
        let context = container.mainContext
        let user = UUID()
        let metadata = CloudSyncMetadata(userID: user)
        context.insert(metadata)
        let original = StoredRecipe(recipe: RecipeLibrary.defaults[0])
        context.insert(original)
        try context.save()
        #expect(throws: SaveFailure.self) {
            try LocalLibrary.restoreCloudRecipes([], replacingIDs: [original.id],
                userID: user, metadata: metadata, in: context, save: { _ in throw SaveFailure() })
        }
        #expect(try context.fetchCount(FetchDescriptor<StoredRecipe>()) == 1)
        #expect(metadata.recipeLibraryAccountID == nil)
        #expect(original.recipe == RecipeLibrary.defaults[0])
        // The next attempt must still restore, rather than upload the starter recipe.
        try LocalLibrary.restoreCloudRecipes([], replacingIDs: [original.id],
            userID: user, metadata: metadata, in: context)
        #expect(try context.fetchCount(FetchDescriptor<StoredRecipe>()) == 0)
    }

    @Test func accountRestoreDoesNotDeleteBrewHistory() throws {
        let container = try testContainer()
        let context = container.mainContext
        let user = UUID()
        let metadata = CloudSyncMetadata(userID: user)
        context.insert(metadata)
        let recipe = RecipeLibrary.defaults[0]
        context.insert(StoredRecipe(recipe: recipe))
        let brew = BrewHistoryEntry(recipeID: recipe.id, recipeName: recipe.name,
            beanID: nil, beanName: nil, duration: 120, water: 250,
            coffeeWeight: 220, steps: recipe.pours.count, recipeSnapshot: recipe)
        context.insert(StoredBrew(entry: brew))
        try context.save()
        try LocalLibrary.restoreCloudRecipes([], replacingIDs: [recipe.id],
            userID: user, metadata: metadata, in: context)
        let history = try context.fetch(FetchDescriptor<StoredBrew>())
        #expect(history.count == 1)
        #expect(history.first?.entry?.recipeSnapshot == recipe)
    }
}
