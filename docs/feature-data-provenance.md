# Feature data provenance and integration notes

## Podcast RSS ingestion added in the cleanroom

`CubbieStreamPlayerLab/Domain/HayReelAudio.swift` and
`CubbieStreamPlayerLab/Services/HayReelListenStore.swift` contain an independently
authored minimal RSS 2.0 parser and additive store entry point. No donor source or
third-party media was copied. Feed parsing follows the public RSS/podcast shape
(channel metadata, item GUID, publication date, enclosure, and iTunes duration).
The implementation accepts HTTPS feed and enclosure URLs only, caps the XML at
4 MiB and episode count at 200, and disables external XML entities. Its data model
does not establish rights, safety, availability, or permission to play a feed.

`HayReelListenStore.importPodcastFeed(data:feedURL:)` is presently a data-layer
entry point. It accepts caller-provided bytes; network loading, a UI route, and
user-facing import are intentionally not claimed or included. IDs hash the
feed endpoint (without fragment) and RSS GUID (falling back to the enclosure URL),
so URLs do not appear in IDs and feeds routed by query parameters stay distinct.
Refreshes using the same feed URL can reattach
saved episode progress and show favorites. The import deduplicates GUIDs and
replaces only episodes for the matching feed, preserving audiobooks and other
shows. Credential-bearing feed/enclosure URLs are rejected; malformed or
nonfinite durations are skipped. Parsing requires direct RSS `rss/channel/item`
ancestry and handles text/CDATA.

`Packages/KyroXCore/Sources/KyroFeatureData/RadioBrowserClient.swift` adds a
read-only, transport-injected station search using the documented JSON search
route, a descriptive User-Agent, bounded inputs, status handling, and fixture
tests. `LetterboxdRSS.swift` constructs a profile RSS URL and parses bounded,
caller-supplied feed data into typed diary/review/list entries. It does not fetch,
poll, crawl, or enrich Letterboxd entries. Its eventual caller must constrain this
to a member importing their own posted content, and must recheck the current
Letterboxd Terms before enabling a feature that retrieves RSS data.

## Candidate history audit (read-only donor trees)

The sibling donor checkouts contained the named candidate paths in their history:

- `kyro-tvos` `KyroSportsStreamMatcher.swift`: observed history includes
  `af9a9edf`, `a5ecc25d`, `d25afc98`, and `4711e920`.
- `kyro-ios` `KyroRadioBrowserClient.swift`: observed initial history includes
  `5621374a`; later history includes `035bd280` and `5c3f0e88`.
- `kyro-ios` `KyroPodcastFeed.swift`: observed initial history includes
  `aa16b778`; later path history includes `5554264b` and `af06554e`.
- `kyro-ios` `LetterboxdFeed.swift`: observed `e69bd053`, followed by `488f9b87`.
- `kyro-tvos` `LetterboxdFeed.swift`: observed port commit `4cae4d6a`.

The first pass inspected commit metadata. Integration also checked imports and
type references at those exact revisions: radio imports Foundation and uses
Kyro radio models; podcast imports CryptoKit, Foundation and FoundationXML;
both Letterboxd candidates import Foundation; the sports matcher imports
Foundation but references Kyro sports models, the channel index, and LiveTV
types. The imports do not establish independent authorship or license rights.
No candidate source was copied or imported. Repository presence alone does not
prove a file's license, ownership,
or permission to reuse it; those questions remain open and block donor reuse absent
explicit provenance and terms verification. The existing cleanroom sports feed and
matcher remain the integration point for sports. No donor matching code or stream
rights are claimed. The ranking pass now selects the strongest 24
candidates after scoring the bounded catalog rather than taking the first 24
matches; ties use provider and channel IDs for stable ordering.

## Public-contract and terms boundaries

Apple's public podcast requirements describe RSS 2.0, globally unique GUIDs, and
podcast item enclosure metadata. This parser uses common fields but accepts missing
GUID/date values and does not claim Apple validation or full compliance. Radio
Browser's official API docs ask clients for a descriptive User-Agent and describe
its service as free but without an uptime guarantee; production attribution,
directory listing, rate policy, and app-store networking constraints still need
lead-side review. Letterboxd says members have RSS feeds for diary entries, reviews,
and lists, while its current Terms broadly restrict automated extraction/export
except own Posted Content or explicit permission. This code has no network fetch,
and Letterboxd import must not be enabled for other members or general catalog
harvesting without terms review/authorization.

References checked: [Apple Podcasts RSS requirements](https://podcasters.apple.com/support/823-podcast-requirements),
[Radio Browser API](https://radios.axiomaudio.com/), [Letterboxd API/RSS access](https://letterboxd.com/api-beta/access/),
and [Letterboxd Terms](https://letterboxd.com/legal/terms-of-use/).
