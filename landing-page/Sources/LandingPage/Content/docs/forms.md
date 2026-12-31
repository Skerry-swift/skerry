---
title: Forms
searchTitle: "Server-side forms in Swift, with or without JavaScript"
published: 2026-12-25
updated: 2026-12-25
description: Declare a form's fields once and get the HTML, the validation, the errors and the protection against spam.
group: server
order: 2
---

A form is three things: what it asks for, what can go wrong, and what happens when it is sent. It needs [a server](/docs/server/) and the `SkerryActions` product.

## Declare it

```swift
struct ContactInput: FormInput {
    var email = ""
    var message = ""

    static let fields: [FormField<Self>] = [
        .email("Your email address", name: "email", \.email),
        .multiline("Message", name: "message", \.message),
    ]
}
```

The list gives each field its label, its type and its rules. Browsers check the rules while someone types, and the server checks them again. There are also `.text`, `.password`, `.url`, `.checkbox` and [`.file`](/docs/accounts/#uploads).

Errors of your own are an enum. `field` says which one to mark:

```swift
enum ContactError: String, FormError {
    case alreadySent

    var message: String { "You have sent us this message already." }
    var field: String? { "message" }
}
```

## Handle it

An action runs when the form is sent and everything in it is valid. This one saves to [a database](/docs/database/):

```swift
let contact = Action<ContactInput, ContactError>("contact") { input, context in
    do {
        try await context.db.query("INSERT INTO contacts (email, message) VALUES (\(input.email), \(input.message))")
    } catch let error as DatabaseError where error.kind == .uniqueViolation {
        throw ContactError.alreadySent
    }
    return .redirect(to: Route.thanks)
}
```

Use `NoFailure` in place of an error enum when nothing of your own can go wrong.

List the site's actions, and give it a key to sign forms with:

```swift
site.actions = [contact, sign, signIn, signOut, setPhoto]
site.sessionKey = env.sessionKey
```

The key is a secret of at least 32 characters, from the environment. `openssl rand -base64 32` makes one. Development works without it.

## Show it

A form goes on a page that is rendered on demand:

```swift
Form(contact, submit: "Send")
```

To arrange it yourself:

```swift
Form(contact) { form in
    form.field(\.email)
    p { "We only use it to answer you." }
    form.field(\.message)
    SubmitButton("Send")
}
```

## What you don't have to write

- **It works without JavaScript.** With it, a script of about 1 KB sends the form without leaving the page. Both use the same action.
- **Errors keep what was typed**, except passwords. The field is marked and focused.
- **Posts from other sites are refused**, and so are forms that were tampered with, filled in by a bot or sent too often: 10 in 10 minutes from one address.

## The same action for an app

Turn on the API, and every action also takes JSON:

```swift
site.actionsAPI = ActionsAPI(keys: ["ios-app": key])
```

```bash
curl https://www.example.com/api/contact \
  -H "Authorization: Bearer $APP_KEY" -H 'Content-Type: application/json' \
  -d '{"email": "ada@example.com", "message": "Hello"}'
```

The answer is `{"next": "…"}`, or an error with a `code` such as `alreadySent`. `/api/openapi.json` describes all of them for tools that generate a client. An action made with `api: .none` stays out of it.
