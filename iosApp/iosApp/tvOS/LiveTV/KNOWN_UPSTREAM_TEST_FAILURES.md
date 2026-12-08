# Upstream tests that fail without any Live TV change

Baseline: CI run 48045894628 on `livetv` at the unchanged upstream app
(upstream `main` at `baef1eab`), Xcode 27.1, Apple TV 4K (3rd generation)
simulator, tvOS 27.0, ad-hoc signed. 3,485 tests ran; these failed:

| Test | Failure |
|---|---|
| `DownloadRecordScopeRegressionTests.testRecordLookupRejectsOutgoingScopeWhenActiveScopeChanges` | `XCTAssertEqual failed: ("nil") is not equal to ("Optional("dl-audiobook-record-scope-regression")")` (line 166) |
| `DownloadScopeLookupTests.testOfflineFallbackRejectsTemporaryHandoffOverlayWhenExpectedOwnerIsNil` | `Timed out waiting for held request to /api/v2/catalog/items/audiobook-scope-test` (line 463) |
| `TVSignInTests.testApprovalCardExplainsEveryWayALookupEnds` | expected "This code isn't for signing in a TV.", got "This code can't be approved here." (line 317) |

These are upstream bugs or test drift and are not fixed here (brief §1.1).
Live TV CI must not add to this list.
