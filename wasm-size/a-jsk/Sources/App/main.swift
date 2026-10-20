import JavaScriptKit

var count = 0
let document = JSObject.global.document
let button = document.createElement("button")
button.textContent = "Count: 0"
let handler = JSClosure { _ in
    count += 1
    button.textContent = .string("Count: \(count)")
    return .undefined
}
_ = button.addEventListener("click", handler)
_ = document.body.appendChild(button)
