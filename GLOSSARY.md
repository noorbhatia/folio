# Folio

Folio answers questions about the user's own documents, entirely on their Mac, citing the exact passages each answer came from.

## Language

**Question**:
What the user asks, in their own words.

**Tag**:
An @-mention of a Document in a Question. It limits the search to the tagged Documents, and within a Thread it stays in force until changed.
_Avoid_: filter, pin, scope

**Standalone Question**:
A follow-up Question rewritten so that it makes sense without its Thread.
_Avoid_: condensed query, rewritten query

**Evidence**:
The numbered Passages given to the model for one Answer.
_Avoid_: context, retrieved docs

**Answer**:
The written response to a Question, built only from its Evidence.
_Avoid_: response, completion, reply

**Answer model**:
The language model that writes Answers. It's the open MLX model when its folder is installed, otherwise Apple's on-device model.
_Avoid_: LLM, engine

**Citation**:
A marker like `[n]` in an Answer, pointing to one Passage of its Evidence.
_Avoid_: reference, footnote, source link

**Not Found**:
The outcome when the Library holds nothing that answers the Question. The user is told; no Answer is invented.

**Quick Answer**:
An Answer written from a single read of the best Passages.

**Deep Answer**:
An Answer written by reading many Passages in batches (or every Passage of the tagged Documents), noting Findings, then combining them.
_Avoid_: research mode

**Finding**:
A fact noted from one batch of a Deep Answer, carrying its Citations.

**Coverage**:
How much a Deep Answer actually read: for example, "40 Passages from 12 Documents".

**Thread**:
A conversation of Turns in which follow-ups can refer back.
_Avoid_: chat, session

**Turn**:
One Question and its Answer within a Thread.
_Avoid_: message, exchange
