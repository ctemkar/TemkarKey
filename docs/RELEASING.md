# Releasing

Standing rule: every version bump merged to `main` gets an annotated tag
`vX.YZ` at the merge commit plus a GitHub Release with the changelog notes
for that version, after CI is green. No binaries are attached to releases
unless a release explicitly calls for them.

Procedure:

1. Merge the version-bump PR only when CI is green (4/4 checks).
2. Verify the `VERSION` file at the merge commit matches the version being
   tagged. If it differs, stop and do not tag that commit.
3. Check that tag `vX.YZ` does not already exist; never overwrite or move
   an existing tag.
4. Create and push an annotated tag at the merge commit:
   `git tag -a vX.YZ <merge-commit> -m "TemkarKey vX.YZ"` then
   `git push origin refs/tags/vX.YZ`.
5. Create the GitHub Release for that tag (for example with
   `gh release create vX.YZ --verify-tag --title "TemkarKey vX.YZ"`
   and notes taken from the `CHANGELOG.md` entry for that version).
6. Delete the merged feature branch.

Documentation-only changes do not bump `VERSION` and do not get a tag or
release.
