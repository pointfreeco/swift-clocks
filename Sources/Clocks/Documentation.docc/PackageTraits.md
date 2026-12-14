# Package traits

Learn how to opt into surfacing the library's issues as runtime warnings and test failures, and how
to get access to the unimplemented clock.

## Overview

The clocks in this library report an issue when they detect that they are being used incorrectly.
By default those issues are surfaced as purple runtime warnings in Xcode, but if you would like them
to also be test failures, you can opt into reporting them with
[IssueReporting][swift-issue-reporting] using [package traits][se-0450].

To enable a trait, update your Package.swift to depend on Clocks with the `traits` argument 
specified: 

```swift
.package(
  url: "https://github.com/pointfreeco/swift-clocks",
  from: "2.0.0",
  traits: [/*Traits to enable*/]
)
```

The following trait(s) are available:

| Trait            | Default | Description                                                                                                           |
| ---------------- | ------- | --------------------------------------------------------------------------------------------------------------------- |
| `IssueReporting` | Off     | Surface logical issues as unobtrusive runtime warnings and test failures, and make ``UnimplementedClock`` available.  |

### IssueReporting

The trait changes two things about the library: how a ``TestClock`` reports issues, and whether or
not ``UnimplementedClock`` exists at all.

* Test clocks can only sleep from isolated contexts. Invoking ``TestClock/sleep(until:tolerance:)``
  from a nonisolated context cannot be deterministically tested. When the library detects this
  invalid situation at runtime it reports and issue (using [IssueReporting][swift-issue-reporting]), 
  which turns into a test failure when running tests. These test failures are turned into purple
  runtime warnings in Xcode when the trait is disabled.
* The ``UnimplementedClock``, along with 
  [`.unimplemented`](<doc:_Concurrency/Clock/unimplemented(fileID:filePath:line:column:)>), are 
  omitted from the library when the trait is disabled.

[se-0450]: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0450-swiftpm-package-traits.md
[swift-issue-reporting]: https://github.com/pointfreeco/swift-issue-reporting
