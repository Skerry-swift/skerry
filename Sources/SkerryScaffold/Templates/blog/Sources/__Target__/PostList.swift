import Skerry
import SkerryContent

/// Posts with their dates, summaries and tags: the home page and each tag's page.
struct PostList: HTML {
    let posts: [Entry<Post>]

    var body: some HTML {
        for post in posts {
            Article(.class("post-card")) {
                PostDetails(post: post)
                Heading { Link(to: .post(slug: post.id)) { post.title } }
                p { post.summary }
                TagLinks(tags: post.tagList)
            }
        }
    }
}

/// When a post was published and last updated, and whether it is a draft.
struct PostDetails: HTML {
    let post: Entry<Post>

    var body: some HTML {
        p(.class("details")) {
            Time(post.date)
            if let updated = post.updated {
                " · Updated "
                Time(updated)
            }
            if post.draft == true {
                " "
                span(.class("draft")) { "Draft" }
            }
        }
    }
}

struct TagLinks: HTML {
    let tags: [PostTag]

    var body: some HTML {
        if !tags.isEmpty {
            ul(.class("tags"), .custom(name: "aria-label", value: "Tags")) {
                for tag in tags {
                    li { Link(to: .tag(tag: tag.slug)) { tag.name } }
                }
            }
        }
    }
}
