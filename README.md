# SQLiteKit

SQLiteKit is a SQLite-first Swift package that keeps SQL visible while adding Swift conveniences for actor-isolated database access, prepared statements, schema synchronization, row mapping, metadata inspection, and SCUL identifiers.


## Documentation

The package includes a Swift-DocC catalog at `Sources/SQLiteKit/SQLiteKit.docc` with guides, examples, best practices, and a tutorial. In Xcode, choose **Product > Build Documentation** to view it.

The documentation is hosted on [docs.iteam.studio](https://docs.iteam.studio), iTeam's documentation website for published package and API references. The SQLiteKit documentation is available directly at [docs.iteam.studio/docc/documentation/sqlitekit](https://docs.iteam.studio/docc/documentation/sqlitekit).

## Quick Example

```swift
import SQLiteKit

let database = try SQLiteDatabase(path: ":memory:")

try await database.schema {
    Table(name: "users")
        .column(name: "id", type: "INTEGER", notNull: true)
        .column(name: "name", type: "TEXT", notNull: true)
        .primaryKey(name: "pk_users", columns: ["id"])
}

let insert = PreparedStatement(
    query: "INSERT INTO users(id, name) VALUES (?, ?)",
    parameters: [.integer(1), .text("Aisha")]
)

_ = try await database.result(parepared: insert)

let users = try await database.result(
    header: true,
    parepared: PreparedStatement(query: "SELECT id, name FROM users")
)

await database.close()
```


## Windows

SQLiteKit supports full Swift on Windows through the `CSQLite` system library.
Install Swift and the Visual Studio C++ build tools, along with SQLite for your
target architecture. From the [SQLite download page](https://www.sqlite.org/download.html),
download the Windows DLL archive and the matching amalgamation archive for
`sqlite3.h`.

Place `sqlite3.dll`, `sqlite3.def`, and `sqlite3.h` in the same directory. From
an x64 Visual Studio Developer PowerShell, generate the import library:

```powershell
$sqliteDir = "$env:USERPROFILE\Downloads\sqlite"
lib.exe /nologo "/def:$sqliteDir\sqlite3.def" /machine:x64 "/out:$sqliteDir\sqlite3.lib"
```

For ARM64, use the matching DLL and `/machine:ARM64` instead.

Create a file named `sqlite3.pc` in that directory, using the installed SQLite
version:

```pkgconfig
prefix=${pcfiledir}
libdir=${prefix}
includedir=${prefix}

Name: SQLite
Description: SQLite database engine
Version: 3.55.0
Libs: -L"${libdir}" -lsqlite3
Cflags: -I"${includedir}"
```

Make the DLL available on `PATH` or beside the consuming executable, and make
the pkg-config file discoverable by SwiftPM:

```powershell
$env:Path = "$sqliteDir;$env:Path"
$env:PKG_CONFIG_PATH = $sqliteDir
swift build --build-system native
swift test --build-system native
```

With Swift 6.4.2 on Windows, the native build system is needed because the
default SwiftBuild compilation fails to locate the MSVC and Windows SDK
headers. The DocC plugin dependency is omitted on Windows to avoid checkout
failures caused by symbolic links.

## Embedded Swift

SQLiteKit supports Embedded Swift as an opt-in SwiftPM trait. Use a toolchain
with the Embedded Swift standard library and a platform that provides SQLite
and POSIX clock functions. The test suite is verified with Swift 6.4.3 on
arm64 macOS and Ubuntu 24.04 Linux on both ARM64 and x86_64.

On macOS, select the installed Embedded-capable toolchain and SDK before
building. Adjust the toolchain path for your installation.

```sh
export PATH="$HOME/Library/Developer/Toolchains/swift-6.4.3-RELEASE.xctoolchain/usr/bin:$PATH"
export SDKROOT="$(xcrun --show-sdk-path)"
swift build --traits Embedded
```

In another Swift package, enable the `Embedded` trait on the SQLiteKit
dependency and the Embedded experimental feature on the consuming target:

```swift
.package(path: "../SQLiteKit", traits: ["Embedded"])
```

```swift
swiftSettings: [.enableExperimentalFeature("Embedded")]
```

The executable must link SQLite and the Embedded Swift Unicode data tables.
The trait declares both libraries. Provide the linker search path for the
Embedded Unicode library from the selected toolchain. For example, with an
arm64 macOS toolchain, run the included smoke test using:

```sh
SWIFT_EMBEDDED_LIB="$(dirname "$(xcrun --find swiftc)")/../lib/swift/embedded/arm64-apple-macos"
swift run --package-path Tests/EmbeddedSmoke \
    --scratch-path "$PWD/.build/embedded-smoke" \
    -Xlinker -L -Xlinker "$SWIFT_EMBEDDED_LIB" \
    -Xlinker -dead_strip_dylibs EmbeddedSmoke
```

On Ubuntu Linux, install SQLite's development headers and use an Embedded-capable
Swift toolchain for your architecture:

```sh
sudo apt-get install libsqlite3-dev
swift build --traits Embedded
```

For Embedded executables on Linux with Swift 6.4.3, use SwiftPM's native
build system (`--build-system native`) and the Embedded Unicode library search
path for the host target. This avoids the full Swift runtime image registration
that the default SwiftBuild linker adds on Linux. The test script below
selects the appropriate build system and link flags automatically.

Run the complete Embedded API test suite on macOS or Linux in both debug and release configurations:

```sh
./Scripts/test-embedded.sh
```

The suite checks the Embedded compilation feature as well as SQL query builders,
schema declaration objects, connection configuration, prepared statements,
precompiled statement reuse, row mappers, all metadata APIs, schema migration,
error recovery, and SCUL identifiers. It reports each test group and assertion
count. Run `swift test` for the full Swift test suite.

To reproduce both suites on Linux with Docker, run the following from the
package directory. Use `linux/amd64` to test x86_64, or `linux/arm64` for ARM64.

```sh
docker run --rm --platform linux/arm64 -v "$PWD:/source:ro" swift:6.4.3-noble \
    sh -ec '
        apt-get update -qq
        apt-get install -y -qq libsqlite3-dev
        mkdir -p /work/SQLiteKit
        cd /source
        tar cf - Package.swift Sources Tests Scripts | tar xf - -C /work/SQLiteKit
        cd /work/SQLiteKit
        swift test
        ./Scripts/test-embedded.sh
    '
```

The Embedded API uses synchronous database and SCUL operations. Serialize
access to a database connection and to SCUL generators from the calling
application. SCUL's `waiting` strategy uses a blocking POSIX sleep.

`SQLiteBlob` is `[UInt8]` in Embedded Swift and `Data` in full Swift.
Embedded query results and row mappers use `SQLiteValue?`, with `nil` for SQL
NULL and enum cases for text, integers, real numbers, and blobs.

```swift
import SQLiteKit

let database = try SQLiteDatabase(path: ":memory:")!
defer { database.close() }

try database.execute(query: "CREATE TABLE users(id INTEGER, name TEXT)")
_ = try database.result(parepared: PreparedStatement(
    query: "INSERT INTO users VALUES (?, ?)",
    parameters: [.integer(1), .text("Aisha")]
))

let result = try database.result(parepared: PreparedStatement(
    query: "SELECT name FROM users WHERE id = ?",
    parameters: [.integer(1)]
))

if case .text(let name) = result?.records.first?.first ?? nil {
    print(name)
}
```

The full Swift build remains available through `swift build` and
`swift test`.
