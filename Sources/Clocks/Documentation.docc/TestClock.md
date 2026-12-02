# ``Clocks/TestClock``

## Topics

### Creating test clocks

- ``_Concurrency/Clock/test``
- ``init(now:)``
- ``init(fileID:filePath:line:column:)``

### Controlling time

- ``advance(by:)``
- ``advance(to:)``
- ``run(timeout:)``
- ``TimeoutError``

### Checking for suspension

- ``checkSleeps()``
- ``SuspensionError``
