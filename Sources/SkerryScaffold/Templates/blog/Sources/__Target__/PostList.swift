import Skerry
import SkerryContent

/// Posts with their dates, summaries and tags: the home page and each tag's page.
struct PostList: HTML {
    let posts: [Entry<Post>]

    var body: some HTML {
        div(.class("post-list")) {
            for post in posts {
                PostCard(post: post)
            }
        }
    }
}

struct PostCard: HTML {
    let post: Entry<Post>

    var body: some HTML {
        Article(.class("post-card")) {
            // The title says which post it is, so the picture adds nothing to read out.
            if let cover = post.coverAsset {
                Img(decorative: cover, width: 1200, height: 630).attributes(.class("cover"))
            } else if let name = post.cover {
                Problem("\(post.id).md names the cover \(name), which is not in Public/")
            }
            PostDetails(post: post)
            Heading { Link(to: .post(slug: post.id)) { post.title } }
            p { post.summary }
            TagLinks(tags: post.tagList)
        }
    }
}

/// A post's cover at the top of its page.
struct Cover: HTML {
    let post: Entry<Post>

    var body: some HTML {
        if let cover = post.coverAsset, let alt = post.coverAlt {
            Img(cover, alt: alt, width: 1200, height: 630, loading: .eager).attributes(.class("cover"))
        } else if let name = post.cover {
            Problem("\(post.id).md needs cover: \(name) to be in Public/, and a coverAlt: line")
        }
    }
}

/// Fails the build with a message.
struct Problem: HTML {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var body: some HTML {
        PageRendering.problem(message)
        return span {}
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
