import JavaScriptKit

/// A click counter, starting at its element's `data-start`.
@_expose(wasm, "island_counter_mount")
@_cdecl("island_counter_mount")
public func mountCounter() {
    let element = JSObject.global.skerryIsland
    var count = Int(element.dataset.start.string ?? "") ?? 0
    let button = JSObject.global.document.createElement("button")
    button.type = "button"
    button.textContent = .string("Count: \(count)")
    let handler = JSClosure { _ in
        count += 1
        button.textContent = .string("Count: \(count)")
        return .undefined
    }
    _ = button.addEventListener("click", handler)
    _ = element.replaceChildren(button)
}
