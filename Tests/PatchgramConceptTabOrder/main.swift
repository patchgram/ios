func expect(_ input: [String], _ expected: [String]) {
    let result = patchgramConceptTabOrder(input, gifts: "gifts", concepts: "concepts", stories: "stories")
    precondition(result == expected, "\(input) became \(result), expected \(expected)")
}
for input in [
    ["gifts", "stories", "concepts", "media"],
    ["concepts", "stories", "gifts", "media"],
    ["gifts", "concepts", "stories", "media"]
] {
    expect(input, ["gifts", "concepts", "stories", "media"])
}
expect(["media", "stories", "gifts", "concepts", "groups"], ["media", "gifts", "concepts", "stories", "groups"])
expect(["stories", "concepts", "media"], ["stories", "concepts", "media"])
expect(["concepts", "gifts", "media"], ["gifts", "concepts", "media"])
expect(["media", "concepts", "groups"], ["media", "concepts", "groups"])
expect(["stories", "gifts", "media"], ["stories", "gifts", "media"])
expect([], [])
print("Concept tab order passed for main gifts/stories tabs, absent tabs and unrelated tabs")

expect(["stories", "gifts", "concepts", "media"], ["stories", "gifts", "concepts", "media"])
expect(["stories", "concepts", "gifts", "media"], ["stories", "gifts", "concepts", "media"])
print("Stories main tab retains priority over Gifts and Concepts")
