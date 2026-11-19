#!/bin/sh
# Regenerates Tests/QuireTests/Fixtures/docs from Fixtures/source using macOS's own converters.
# The documents are self-authored for tests, so there are no licensing concerns.
set -eu
cd "$(dirname "$0")/../Tests/QuireTests/Fixtures"
mkdir -p docs
for pair in quarterly-report:docx team-meeting:rtf handbook:odt warranty:doc; do
  name=${pair%%:*}; ext=${pair##*:}
  textutil -convert "$ext" -font Helvetica "source/$name.txt" -output "docs/$name.$ext"
done
cupsfilter -m application/pdf source/lease.txt > docs/lease.pdf 2>/dev/null
cp source/sourdough.md source/photosynthesis.txt source/kyoto-guide.html docs/
# An image-only PDF: no text layer, like a scan.
sips -s format pdf /System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericDocumentIcon.icns --out docs/scanned.pdf >/dev/null
printf 'not a document\n' > docs/notes.xyz
