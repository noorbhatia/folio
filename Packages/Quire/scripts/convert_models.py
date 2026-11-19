# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = [
#   "coreai-torch @ git+https://github.com/apple/coreai-torch",
#   "torch>=2.8",
#   "transformers==4.57.3",
#   "numpy",
# ]
# ///
"""Convert Quire's search models to Core AI and write the tokenizer parity fixtures.

Dev-time only: this downloads Python packages and Hugging Face weights. Quire itself never
touches the network. Run it from anywhere:

    uv run Packages/Quire/scripts/convert_models.py

Writes:
  Sources/Quire/Resources/Models/{embedder,reranker}.aimodel, *-vocab.txt, models.json, NOTICE
  Tests/QuireTests/Fixtures/tokenizer_parity.json
"""

import asyncio
import json
import shutil
import sys
from pathlib import Path

import coreai_torch
import numpy as np
import torch
from coreai.authoring import AIModelAsset
from coreai.runtime import NDArray
from huggingface_hub import HfApi
from transformers import AutoModel, AutoModelForSequenceClassification, AutoTokenizer

QUIRE = Path(__file__).resolve().parents[1]
OUT = QUIRE / "Sources/Quire/Resources/Models"
FIXTURES = QUIRE / "Tests/QuireTests/Fixtures"

EMBEDDER_ID = "BAAI/bge-small-en-v1.5"  # MIT
RERANKER_ID = "cross-encoder/ms-marco-MiniLM-L-6-v2"  # Apache-2.0
QUERY_PREFIX = "Represent this sentence for searching relevant passages: "
PRECISION = torch.float16  # the Neural Engine computes in FP16
EMBED_FUNCTIONS = [(1, 128), (16, 256), (16, 512)]  # (batch, length): queries, then passages
RERANK_FUNCTIONS = [(16, 256), (16, 512)]


class Embedder(torch.nn.Module):
    """input_ids, attention_mask (int32 [B, L]) -> L2-normalised CLS embedding (float32 [B, D])."""

    def __init__(self, bert: torch.nn.Module):
        super().__init__()
        self.bert = bert

    def forward(self, input_ids: torch.Tensor, attention_mask: torch.Tensor) -> torch.Tensor:
        hidden = self.bert(input_ids=input_ids.long(), attention_mask=attention_mask.long()).last_hidden_state
        cls = hidden[:, 0].float()
        return cls / torch.sqrt((cls * cls).sum(dim=-1, keepdim=True) + 1e-12)


class Reranker(torch.nn.Module):
    """input_ids, attention_mask, token_type_ids (int32 [B, L]) -> relevance logit (float32 [B])."""

    def __init__(self, model: torch.nn.Module):
        super().__init__()
        self.model = model

    def forward(self, input_ids, attention_mask, token_type_ids) -> torch.Tensor:
        out = self.model(
            input_ids=input_ids.long(),
            attention_mask=attention_mask.long(),
            token_type_ids=token_type_ids.long(),
        )
        return out.logits[:, 0].float()


def _decomp_empty_permuted(size, physical_layout, **kwargs):
    # Same workaround as apple/coreai-models' converter.py: not in coreai_torch's decomp table.
    perm = [0] * len(physical_layout)
    for i, p in enumerate(physical_layout):
        perm[p] = i
    return torch.empty([size[p] for p in physical_layout], **kwargs).permute(perm)


def dummy_inputs(batch: int, length: int, count: int) -> tuple[torch.Tensor, ...]:
    ids = torch.full((batch, length), 1000, dtype=torch.int32)
    mask = torch.zeros((batch, length), dtype=torch.int32)
    mask[:, : length // 2] = 1  # a partly padded mask keeps the masking path in the graph
    types = torch.zeros((batch, length), dtype=torch.int32)
    return (ids, mask, types)[:count]


def convert(wrapper, functions, input_names, output_name, path: Path) -> None:
    """Export `wrapper` once per (batch, length) into one asset whose functions share weights."""
    converter = coreai_torch.TorchConverter(mode=coreai_torch.TorchConverter.Mode.RELEASE)
    table = coreai_torch.get_decomp_table()
    table[torch.ops.aten.empty_permuted.default] = _decomp_empty_permuted
    wrapper.eval()
    for batch, length in functions:
        with torch.no_grad():
            exported = torch.export.export(wrapper, args=dummy_inputs(batch, length, len(input_names)))
        converter.add_exported_program(
            exported.run_decompositions(table),
            input_names=list(input_names),
            output_names=[output_name],
            entrypoint_name=f"b{batch}_l{length}",
        )
    program = converter.to_coreai()
    if path.exists():
        shutil.rmtree(path)
    program.save_asset(path)
    print(f"saved {path.relative_to(QUIRE)}")


def pad_batch(encoded: dict, batch: int, length: int, names: list[str]) -> dict[str, np.ndarray]:
    """Right-pad token rows to `length`, and pad the batch with [CLS]-only rows (never fully masked)."""
    out = {}
    for name in names:
        rows = [list(r) for r in encoded[name]]
        arr = np.zeros((batch, length), dtype=np.int32)
        for i, r in enumerate(rows):
            arr[i, : len(r)] = r
        for i in range(len(rows), batch):
            if name == "input_ids":
                arr[i, 0] = 101  # [CLS]
            elif name == "attention_mask":
                arr[i, 0] = 1
        out[name] = arr
    return out


async def run_asset(path: Path, function: str, inputs: dict[str, np.ndarray]) -> np.ndarray:
    asset = AIModelAsset.load(path)
    async with asset.executable() as model:
        fn = model.load_function(function)
        outputs = await fn({k: NDArray(v) for k, v in inputs.items()})
        return np.array(next(iter(outputs.values())).numpy(), dtype=np.float32)


SENTENCES = [
    "Either party may terminate this agreement with 60 days' written notice.",
    "The tenant forfeits the security deposit if the lease ends before month twelve.",
    "Quarterly revenue grew 12% to $4.2 billion, driven by services.",
    "Photosynthesis converts light energy into chemical energy stored in glucose.",
]
QUERIES = ["when can I end the lease early?", "how much did revenue grow?"]


def check_embedder(fp32: torch.nn.Module, tokenizer) -> None:
    for batch, length in EMBED_FUNCTIONS:
        texts = ([QUERY_PREFIX + q for q in QUERIES] + SENTENCES)[:batch]
        enc = tokenizer(texts, truncation=True, max_length=length)
        inputs = pad_batch(enc, batch, length, ["input_ids", "attention_mask"])
        got = asyncio.run(run_asset(OUT / "embedder.aimodel", f"b{batch}_l{length}", inputs))
        with torch.no_grad():
            want = Embedder(fp32)(torch.from_numpy(inputs["input_ids"]), torch.from_numpy(inputs["attention_mask"])).numpy()
        cosines = [float(np.dot(got[i], want[i])) for i in range(len(texts))]
        print(f"embedder b{batch}_l{length}: min cosine vs FP32 = {min(cosines):.5f}")
        assert min(cosines) >= 0.99, f"embedder parity failed: {cosines}"


def check_reranker(fp32: torch.nn.Module, tokenizer) -> None:
    pairs = [(q, s) for q in QUERIES for s in SENTENCES]
    for batch, length in RERANK_FUNCTIONS:
        chunk = pairs[:batch]
        enc = tokenizer([p[0] for p in chunk], [p[1] for p in chunk], truncation=True, max_length=length)
        inputs = pad_batch(enc, batch, length, ["input_ids", "attention_mask", "token_type_ids"])
        got = asyncio.run(run_asset(OUT / "reranker.aimodel", f"b{batch}_l{length}", inputs))
        with torch.no_grad():
            want = Reranker(fp32)(*(torch.from_numpy(inputs[n]) for n in ["input_ids", "attention_mask", "token_type_ids"])).numpy()
        delta = float(np.max(np.abs(got[: len(chunk)] - want[: len(chunk)])))
        print(f"reranker b{batch}_l{length}: max |logit delta| vs FP32 = {delta:.4f}")
        assert delta <= 0.1, f"reranker parity failed: {got[:len(chunk)]} vs {want[:len(chunk)]}"


PARITY_SINGLES = [
    "Hello, World!",
    "Either party may terminate this agreement with 60 days' notice.",
    "Café naïve résumé — déjà vu",
    "北京欢迎你 and 東京タワー",
    "e-mail: john.doe@example.com; price $1,250.00 (USD)",
    "Supercalifragilisticexpialidocious antidisestablishmentarianism",
    "   leading and trailing whitespace\t\n",
    "emoji 😀 test 🚀 ✨",
    "Ｆｕｌｌｗｉｄｔｈ ｃｈａｒａｃｔｅｒｓ",
    "control\u0000chars​zero­width",
    "UPPER lower MiXeD can't won't",
    "numbers 3.14159 2026-11-19 #42 ½ ²",
    "x" * 120,
    QUERY_PREFIX + "when can I end the lease early?",
    " ".join(["tokenization"] * 200),
]
PARITY_PAIRS = [
    ("when can I end the lease?", "Either party may terminate this agreement with 60 days' notice."),
    ("short question", " ".join(["long passage text"] * 200)),
    (" ".join(["long question"] * 150), " ".join(["long passage"] * 150)),
]


def write_parity_fixtures(embed_tok, rerank_tok) -> None:
    cases = []
    for text in PARITY_SINGLES:
        for max_length in (128, 512):
            enc = embed_tok(text, truncation=True, max_length=max_length)
            cases.append({"text": text, "maxLength": max_length, "inputIds": enc["input_ids"], "tokenTypeIds": enc["token_type_ids"]})
    for a, b in PARITY_PAIRS:
        for max_length in (256, 512):
            enc = rerank_tok(a, b, truncation=True, max_length=max_length)
            cases.append({"text": a, "pair": b, "maxLength": max_length, "inputIds": enc["input_ids"], "tokenTypeIds": enc["token_type_ids"]})
    FIXTURES.mkdir(parents=True, exist_ok=True)
    (FIXTURES / "tokenizer_parity.json").write_text(json.dumps({"cases": cases}, ensure_ascii=False, indent=1))
    print(f"wrote {len(cases)} tokenizer parity cases")


def main() -> int:
    OUT.mkdir(parents=True, exist_ok=True)
    api = HfApi()
    revisions = {mid: api.model_info(mid).sha for mid in (EMBEDDER_ID, RERANKER_ID)}

    embed_tok = AutoTokenizer.from_pretrained(EMBEDDER_ID, revision=revisions[EMBEDDER_ID])
    rerank_tok = AutoTokenizer.from_pretrained(RERANKER_ID, revision=revisions[RERANKER_ID])

    bert16 = AutoModel.from_pretrained(EMBEDDER_ID, revision=revisions[EMBEDDER_ID], torch_dtype=PRECISION, attn_implementation="sdpa")
    convert(Embedder(bert16), EMBED_FUNCTIONS, ["input_ids", "attention_mask"], "embedding", OUT / "embedder.aimodel")
    ce16 = AutoModelForSequenceClassification.from_pretrained(RERANKER_ID, revision=revisions[RERANKER_ID], torch_dtype=PRECISION, attn_implementation="sdpa")
    convert(Reranker(ce16), RERANK_FUNCTIONS, ["input_ids", "attention_mask", "token_type_ids"], "logit", OUT / "reranker.aimodel")

    bert32 = AutoModel.from_pretrained(EMBEDDER_ID, revision=revisions[EMBEDDER_ID], torch_dtype=torch.float32).eval()
    ce32 = AutoModelForSequenceClassification.from_pretrained(RERANKER_ID, revision=revisions[RERANKER_ID], torch_dtype=torch.float32).eval()
    check_embedder(bert32, embed_tok)
    check_reranker(ce32, rerank_tok)

    embed_tok.save_vocabulary(str(OUT), filename_prefix="embedder")
    rerank_tok.save_vocabulary(str(OUT), filename_prefix="reranker")
    write_parity_fixtures(embed_tok, rerank_tok)

    def describe(model_id, asset, vocab, functions, inputs, output, extra):
        return {
            "hfModel": model_id,
            "revision": revisions[model_id],
            "version": f"{model_id}@{revisions[model_id][:12]}/fp16",
            "asset": asset,
            "vocab": vocab,
            "inputs": inputs,
            "output": output,
            "functions": [{"name": f"b{b}_l{l}", "batch": b, "length": l} for b, l in functions],
            **extra,
        }

    manifest = {
        "embedder": describe(EMBEDDER_ID, "embedder.aimodel", "embedder-vocab.txt", EMBED_FUNCTIONS,
                             ["input_ids", "attention_mask"], "embedding",
                             {"dimension": bert16.config.hidden_size, "queryPrefix": QUERY_PREFIX}),
        "reranker": describe(RERANKER_ID, "reranker.aimodel", "reranker-vocab.txt", RERANK_FUNCTIONS,
                             ["input_ids", "attention_mask", "token_type_ids"], "logit", {}),
    }
    (OUT / "models.json").write_text(json.dumps(manifest, indent=2))
    (OUT / "NOTICE").write_text(
        f"{EMBEDDER_ID} (revision {revisions[EMBEDDER_ID]}) is licensed under the MIT License: "
        f"https://huggingface.co/{EMBEDDER_ID}\n"
        f"{RERANKER_ID} (revision {revisions[RERANKER_ID]}) is licensed under the Apache License 2.0: "
        f"https://huggingface.co/{RERANKER_ID}\n"
    )
    print("done")
    return 0


if __name__ == "__main__":
    sys.exit(main())
