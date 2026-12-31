---
title: Sign-in and uploads
searchTitle: "Sign-in and file uploads in a Swift website"
published: 2026-12-25
updated: 2026-12-25
description: Remember who a visitor is, say which pages need an account, and accept files safely.
group: server
order: 4
---

Skerry has sessions and rules, but no accounts of its own: where people are kept and how a password is checked is up to you, or to a sign-in service.

## Remember the visitor

A session is a signed cookie. This action checks a password and puts the user's id in it:

```swift
let signIn = Action<SignInInput, SignInError>("sign-in", api: .none) { input, context in
    guard let user = try await users.check(input.email, password: input.password) else {
        throw SignInError.wrongPassword
    }
    context.session.rotate()
    context.session["user"] = user.id
    return .redirect(to: Route.account)
}
```

`rotate()` gives the visitor a new session at the moment they sign in, so an older one is worth nothing. Store passwords only as hashes made for the purpose, such as Argon2 or bcrypt. Skerry doesn't include one.

Signing out ends it:

```swift
let signOut = Action<NoInput, NoFailure>("sign-out", requires: [.signedIn]) { _, context in
    context.session.signOut()
    return .redirect(to: Route.home)
}
```

The visitor can read what is in their session, though not change it. Keep an id there, not a secret.

## Turn the session into a user

Middleware runs before every page rendered on demand, every form and every API call. It can set values for them:

```swift
enum UserKey: ContextKey { typealias Value = User }

extension VisitorContext {
    var user: User? { values[UserKey.self] }
}
```

```swift
let findUser: Middleware<Route> = { context in
    guard let id = context.session?["user"] else { return }
    context.values[UserKey.self] = try await users.find(id)
}
```

Because it looks the user up each time, someone you remove is out at their next click.

## Say who may go where

```swift
extension Requirement {
    static let signedIn = Requirement("signed in") { $0.user != nil }
}
```

```swift
site.middleware = [findUser]
site.requirements = { route in
    switch route {
    case .account: [.signedIn]
    default: []
    }
}
site.signIn = { _ in .signIn }
```

A visitor who isn't signed in is sent to the page `site.signIn` names. Give actions their own rule too, as `signOut` has above: an API call has no page, so only `requires:` stops it.

## Uploads

A file is a field like any other, with the types you accept and a limit:

```swift
struct PhotoInput: FormInput {
    var photo: UploadedFile?

    static let fields: [FormField<Self>] = [
        .file("Photo", name: "photo", \.photo, types: [.jpeg, .png], maxSize: .mb(5)),
    ]
}
```

```swift
let setPhoto = Action<PhotoInput, NoFailure>("set-photo", requires: [.signedIn]) { input, context in
    try input.photo?.move(to: photoFolder.appending(path: UUID().uuidString))
    return .redirect(to: Route.account)
}
```

- The file goes to disk while it arrives, and is deleted when the action ends unless you move it.
- Its type comes from its first bytes, not from its name.
- Don't use the visitor's file name as a path. Make up your own, as above.
