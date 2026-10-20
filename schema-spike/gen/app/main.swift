import Foundation
import SchemaOrg

// Realistic nodes. Same source for every variant.

var author = Person()
author.name = "Ada Example"
author.url = "https://example.com/ada"

var publisher = Organization()
publisher.name = "Example Press"
publisher.logo = "https://example.com/logo.png"          // ImageObject or URL: literal picks .url

var article = Article()
article.id = "https://example.com/posts/swift#article"
article.headline = "Swift on the server, </script> and all"
article.author = .person(author)
article.publisher = .organization(publisher)
article.datePublished = "2026-10-17T09:00:00+01:00"   // Date or DateTime: literal picks by "T"
article.dateModified = "2026-10-17"
article.image = "https://example.com/cover.jpg"
article.wordCount = 1200
article.isAccessibleForFree = true

var shop = LocalBusiness()                               // an Organization and a Place
shop.name = "Corner Records"
shop.telephone = "+44 20 7946 0000"
var address = PostalAddress()
address.streetAddress = "1 High Street"
address.addressLocality = "London"
address.postalCode = "N1 1AA"
address.addressCountry = "GB"                            // Country or Text: literal picks .text
shop.address = .postalAddress(address)
var geo = GeoCoordinates()
geo.latitude = .number(Decimal(string: "51.5362")!)
geo.longitude = .number(Decimal(string: "-0.1033")!)
shop.geo = .geoCoordinates(geo)
var hours = OpeningHoursSpecification()
hours.dayOfWeek = .saturday
hours.opens = "10:00:00"
hours.closes = "18:00:00"
shop.openingHoursSpecification = hours
shop.priceRange = "££"

var offer = Offer()
offer.price = .number(Decimal(string: "19.99")!)
offer.priceCurrency = "GBP"
offer.availability = .inStock
offer.itemCondition = .newCondition
offer.seller = .organization(shop)                       // LocalBusiness where an Organization is expected
offer.url = "https://example.com/p/vinyl"

var product = Product()
product.name = "Blue Train (vinyl)"
product.sku = "BT-1957"
product.offers = .offer(offer)
var brand = Brand()
brand.name = "Blue Note"
product.brand = .brand(brand)

var band = MusicGroup()
band.name = "The Examples"
var event = MusicEvent()
event.name = "The Examples live"
event.startDate = "2026-11-20T19:30:00Z"
event.location = .place(shop)                            // LocalBusiness where a Place is expected
event.performer = .organization(band)
event.eventStatus = .eventScheduled
event.eventAttendanceMode = .offlineEventAttendanceMode
event.offers = .offer(offer)

let nodes: [(String, any JSONLDNode)] = [("Article", article), ("Product", product), ("MusicEvent", event), ("LocalBusiness", shop)]
var failures = 0
for (label, n) in nodes {
    let json = render(n)
    let ok = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) != nil
    if !ok { failures += 1 }
    print("== \(label) valid=\(ok)")
    print(json)
}
print(edited())
exit(failures == 0 ? 0 : 1)
