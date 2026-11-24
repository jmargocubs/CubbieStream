# Collections transport and Build 111 comparison

Read-only reference: `jmargocubs/Kyro` tag `kyro-ios-v1.0.111-build111-rc1`, commit
`840a9406807043bf81a235b17f054ce6850efd02`. Examined
`iosApp/iosApp/Networking/SiloAPI.swift`,
`Networking/APIv2/APIv2Client.swift`, `Networking/APIv2/APIv2CatalogModels.swift`,
`Networking/APIv2/APIv2LibraryModels.swift`, and
`Screens/Collections/LibraryCollectionDetailViewModel.swift`. No donor source
was copied into Kyro X (the Silo-derived donor code has AGPL licensing).

Build 111 authenticates with Silo's native API, reads
`GET /api/v2/user/libraries`, then each library's
`GET /api/v2/library/{id}/collections`. Curated collections and the
`user_collections` group require **different** catalog sources:
`source=library_collection` and `source=user_collection`, respectively.
`GET /api/v2/catalog` uses `collection_id`, `library_id`/`type` where
appropriate, and an opaque `cursor` until `page.has_more` is false. A failed
or invalid continuation is not an empty collection.

Kyro X's current `.silo` connection instead authenticates to a separate
Jellyfin-compatible listener using `Users/AuthenticateByName`, and its
`BoxSet`/`ParentId` queries can only see collections exposed by that listener.
`SiloNativeAPIProbe` expressly rejects native listener sign-in. This is an
authentication/transport boundary, **not** a provider-ID conversion problem:
the compatibility token and MediaBrowser item IDs must not be assumed to be
native v2 profile credentials and content IDs. Sending that token to the
native listener, or treating a native content ID as a MediaBrowser playback ID,
would be unsafe. Native curated/manual/smart collections absent from `BoxSet`
cannot be recovered by paging `BoxSet` more thoroughly. Completing that part
requires a native Silo adapter with profile-aware authentication and stable
native-content-to-playback identity mapping (or a reviewed licensing decision
before reusing Silo-original code). The compatibility path alone cannot
promise parity with Build 111.

The compatibility-side fixes independently page mixed Movie/Series membership,
carry provider-owned records missing from the local catalog into collection-only
browse results, and distinguish incomplete reads from true empty responses.
The existing collection UI and provider-neutral playback contract remain intact.
