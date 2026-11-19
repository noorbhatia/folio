# The Library keeps its own copies

Adding a file copies it into the Library directory. There are no live references and no folder watching, so a Library is self-contained and portable, and a sandboxed app never needs security-scoped bookmarks. The original path is stored only so that re-adding the same file replaces the stale version instead of duplicating it. The cost is duplicate disk space.
