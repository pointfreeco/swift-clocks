# Package traits

Learn how to opt into surfacing the library's issues as runtime warnings and test failures.

## Overview

The clocks in this library report an issue when they detect that they are being used incorrectly.
By default those issues are logged to the console, which keeps the library free of dependencies.
If you would like them to be more prominent, you can opt into reporting them with
[Issue Reporting][swift-issue-reporting] using [package traits][se-0450].

The following trait is available:

| Trait            | Default | Description                                                                 |
| ---------------- | ------- | --------------------------------------------------------------------------- |
| `IssueReporting` | Off     | Surface logical issues as unobtrusive runtime warnings and test failures.   |

### Enabling issue reporting

To enable the trait, list it when declaring the dependency on the library:

```swift
.package(
  url: "https://github.com/pointfreeco/swift-clocks",
  from: "2.0.0",
  traits: ["IssueReporting"]
)
```

Traits are unioned across the package graph, so if any other package you depend on enables
`IssueReporting`, it is enabled for your use of the library too.

### What the trait changes

The library reports an issue in the following situations:

  * A property or method is accessed on an ``UnimplementedClock``.
  * ``TestClock/run(timeout:file:line:)`` times out while there are still suspended sleeps.
  * A ``TestClock`` is asked to sleep from a nonisolated context, where it cannot be
    deterministically tested.

With the `IssueReporting` trait enabled these issues are passed to Issue Reporting's `reportIssue`,
which causes a test failure when run in tests, and an unobtrusive, purple runtime warning in Xcode
when run in an app or preview. They also become customizable using Issue Reporting's tools, such as
`withIssueReporters` and `withExpectedIssue`.

With the trait disabled, these issues are logged as warnings using `os.Logger` on Apple platforms,
and printed to the console on all other platforms. Issue Reporting is not compiled into your
library or application.

> Important: Without the `IssueReporting` trait, issues do **not** cause test failures. In
> particular, an ``UnimplementedClock`` will not fail a test when it is used, and so if you depend
> on that behavior to prove that a feature does not need a clock, be sure to enable the trait.

### Testing the library with a trait

To run the library's own tests with issue reporting enabled, pass the trait on the command line:

```sh
swift test --traits IssueReporting
```

[se-0450]: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0450-swiftpm-package-traits.md
[swift-issue-reporting]: https://github.com/pointfreeco/swift-issue-reporting
