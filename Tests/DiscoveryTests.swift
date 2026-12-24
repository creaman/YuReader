import Foundation

@main struct DiscoveryTests {
    static func main() throws {
        let link = ArxivQuery(text: "https://arxiv.org/pdf/1412.6980v9.pdf#page=3")
        precondition(link.identifier == "1412.6980v9")
        precondition(ArxivQuery(text: "cond-mat/0303516").identifier == "cond-mat/0303516")
        let url = try ArxivQuery(text: "C++ & R&D", order: .updated, start: 20).url()
        precondition(url.absoluteString.contains("%2B%2B"))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        precondition(items.contains(URLQueryItem(name: "start", value: "20")))
        precondition(items.contains(URLQueryItem(name: "sortBy", value: "lastUpdatedDate")))
        precondition(items.count == 5)
        print("PASS ID, URL, encoding, pagination, ordering")

        func feed(_ entry: String, total: Int) throws -> ArxivPage {
            let xml = """
            <feed xmlns:opensearch="urn:test" xmlns:arxiv="urn:arxiv">
            <opensearch:totalResults>\(total)</opensearch:totalResults>\(entry)</feed>
            """
            return try ArxivFeed().decode(Data(xml.utf8), start: 0)
        }
        let empty = try feed("", total: 0)
        precondition(empty.papers.isEmpty)
        let page = try feed("""
            <entry><id>http://arxiv.org/abs/1412.6980v9</id><title>A &amp; B</title>
            <summary>First
            line</summary><author><name>One</name></author><author><name>Two</name></author>
            <arxiv:doi>10.1234/test</arxiv:doi><arxiv:journal_ref>Example Journal</arxiv:journal_ref>
            <arxiv:primary_category term="cs.LG"/></entry>
            """, total: 1)
        let paragraphs = try feed("<entry><id>http://arxiv.org/abs/1412.6980v9</id><title>Title</title><summary>One\nline\n\nTwo</summary></entry>",total:1)
        precondition(paragraphs.papers.first?.abstract == "One line\n\nTwo")
        let paper = page.papers[0]
        precondition(paper.title == "A & B" && paper.abstract == "First line")
        precondition(paper.doi == "10.1234/test" && paper.journal == "Example Journal")
        precondition(paper.authors == ["One", "Two"] && paper.category == "cs.LG")
        precondition((try? feed("<entry><title>Error</title><summary>Bad query</summary></entry>", total: 1)) == nil)
        precondition((try? feed("<entry>", total: 1)) == nil)
        print("PASS Atom fields, empty results, invalid feed, API errors")
    }
}
