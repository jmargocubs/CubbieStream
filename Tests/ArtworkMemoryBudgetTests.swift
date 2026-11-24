import Foundation

@main
struct ArtworkMemoryBudgetTests {
    static func main() {
        var budget = ArtworkMemoryBudget<String>(limit: 100)
        precondition(budget.store(key: "a", cost: 40).isEmpty)
        precondition(budget.store(key: "b", cost: 40).isEmpty)
        precondition(budget.residentCount == 2)
        precondition(budget.residentCost == 80)

        budget.touch("a")
        let evicted = budget.store(key: "c", cost: 40)
        precondition(evicted.map(\.key) == ["b"], "The least recently used entry is the one removed")
        precondition(budget.contains("a"))
        precondition(budget.contains("c"))
        precondition(!budget.contains("b"))
        precondition(budget.residentCost == 80)

        let replaced = budget.store(key: "a", cost: 50)
        precondition(replaced.isEmpty)
        precondition(budget.residentCost == 90)

        budget.protectedKeys = ["c"]
        let protectedEviction = budget.store(key: "d", cost: 40)
        precondition(protectedEviction.map(\.key) == ["a"], "Visible keys are preferred over unprotected newer entries")
        let pressure = budget.resize(limit: 50)
        precondition(pressure.map(\.key) == ["d"] && budget.contains("c"))

        precondition(budget.store(key: "huge", cost: 500).isEmpty)
        precondition(!budget.contains("huge"), "One entry larger than the budget is not retained")
        precondition(budget.contains("c"))
        precondition(budget.residentCost == 40)

        let cleared = budget.removeAll()
        precondition(cleared.count == 1)
        precondition(budget.residentCount == 0)
        precondition(budget.residentCost == 0)
        print("Artwork memory budget tests passed")
    }
}
