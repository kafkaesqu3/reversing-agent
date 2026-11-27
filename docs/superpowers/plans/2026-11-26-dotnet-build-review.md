# Source-backed .NET build review

FLARE's dnSpy console can render a managed type as C# and Common Intermediate Language (IL). This workflow lets an operator publish those two views of a library compiled from their C# sources. The static analyst and verifier read the published text and its provenance through MCP. The November 10 static-analysis design remains a separate proposal.

## Implementation

1. Build the operator-side publisher in `tools/dotnet-build-review/publish.py`. Compile explicitly selected C# source files with the in-box .NET Framework compiler in a temporary directory. Render the selected type with the installed dnSpy console in both languages. Replace one named JSON report atomically after both operations succeed. Record tool, source, and assembly hashes. Exercise missing types, invalid sources, and repeated publication.
2. Add a read-only stdio server in the same directory. `dotnet_build_info` describes one named report and gives its revision. `dotnet_build_view` requires that revision and returns a bounded page of C# or IL. Restrict reads to valid report names in the store. Exercise unknown names, invalid ranges, and changes between calls.
3. Register `dotnet-build-review` in the installer, tool catalog, static analyst, and verifier. Give it a dedicated environment and a published example named `example`. Use `dotnet_build_info` for unattended verification. Exercise configuration, tool grants, and command reconstruction.
4. Run the publisher and the MCP client on FLARE. Verify that the example's C# doubles the input, that its IL loads two and multiplies, and that the two views identify the same build. Run the repository's regression suite and check generated agent resources.

## Review focus

Only the operator-side publishing command compiles source or starts dnSpy. The reader accepts report names, languages, revisions, and pagination. A failed publish must preserve a previous report. Readers must detect replacement between viewing the metadata and retrieving a page.
