"""誤字検出モデル (sbintuitions/ja-typo-detector-modernbert-ja-base-*) を Core ML に変換する。

    uv run --python 3.12 --with torch --with "transformers>=5" --with coremltools \
        python Tools/convert_typo_detector.py [サイズ] [出力先]

出力: <出力先>/TypoDetector.mlpackage と tokenizer.json。
入力は長さ 128 に詰めたトークン列と、その有効範囲。出力はトークンごとのラベルの確率 (softmax 後)。
"""
import os
import shutil
import sys

import coremltools as ct
import numpy as np
import torch
from huggingface_hub import hf_hub_download
from transformers import AutoModelForTokenClassification, AutoTokenizer
from transformers.models.modernbert import modeling_modernbert


def rotate_half(x):
    # 元の実装は x.shape から半分の位置を計算し、その整数化が Core ML に変換できない。chunk なら形に依らない。
    x1, x2 = torch.chunk(x, 2, dim=-1)
    return torch.cat((-x2, x1), dim=-1)


modeling_modernbert.rotate_half = rotate_half

SIZE = sys.argv[1] if len(sys.argv) > 1 else "130m"
OUT = sys.argv[2] if len(sys.argv) > 2 else "vendor/models/typo-detector"
NAME = f"sbintuitions/ja-typo-detector-modernbert-ja-base-{SIZE}"
LENGTH = 128


class Wrapper(torch.nn.Module):
    def __init__(self, model):
        super().__init__()
        self.model = model
        self.window = model.config.local_attention // 2

    def forward(self, input_ids, attention_mask):
        # 注意の範囲は自分で作って渡す (transformers の作り方は Core ML に変換できない演算を使うため)。
        # 全体を見る層: 有効なトークンだけを見る。窓の層: さらに距離が窓の半分以内のものだけを見る。
        keys = attention_mask[:, None, None, :].to(torch.float32)
        pos = torch.arange(LENGTH)
        near = ((pos[:, None] - pos[None, :]).abs() <= self.window).to(torch.float32)[None, None]
        neg = torch.tensor(-1e4)
        full = (1.0 - keys) * neg
        sliding = (1.0 - keys * near) * neg
        masks = {"full_attention": full, "sliding_attention": sliding}
        logits = self.model(input_ids=input_ids, attention_mask=masks).logits
        return torch.softmax(logits, dim=-1)


def main():
    tok = AutoTokenizer.from_pretrained(NAME)
    model = AutoModelForTokenClassification.from_pretrained(NAME, attn_implementation="eager").eval()
    wrapper = Wrapper(model).eval()

    ids = torch.full((1, LENGTH), tok.pad_token_id, dtype=torch.int32)
    mask = torch.zeros((1, LENGTH), dtype=torch.int32)
    sample = tok("本日は晴天なので、公園に行って散歩をしよう思います。", return_tensors="pt")["input_ids"][0]
    ids[0, : len(sample)] = sample
    mask[0, : len(sample)] = 1
    with torch.no_grad():
        traced = torch.jit.trace(wrapper, (ids, mask))
        ref = wrapper(ids, mask).numpy()

    ml = ct.convert(
        traced,
        inputs=[
            ct.TensorType(name="input_ids", shape=(1, LENGTH), dtype=np.int32),
            ct.TensorType(name="attention_mask", shape=(1, LENGTH), dtype=np.int32),
        ],
        outputs=[ct.TensorType(name="probs", dtype=np.float32)],
        compute_precision=ct.precision.FLOAT16,
        minimum_deployment_target=ct.target.macOS13,
    )
    labels = [model.config.id2label[i] for i in range(model.config.num_labels)]
    ml.user_defined_metadata["labels"] = ",".join(labels)
    ml.user_defined_metadata["source"] = NAME
    ml.short_description = f"{NAME} (MIT License)"

    got = ml.predict({"input_ids": ids.numpy(), "attention_mask": mask.numpy()})["probs"]
    n = len(sample)
    print("最大差 (有効範囲):", float(np.abs(got[0, :n] - ref[0, :n]).max()))
    print("ラベル一致:", bool((got[0, :n].argmax(-1) == ref[0, :n].argmax(-1)).all()))

    os.makedirs(OUT, exist_ok=True)
    path = os.path.join(OUT, "TypoDetector.mlpackage")
    shutil.rmtree(path, ignore_errors=True)
    ml.save(path)
    shutil.copy(hf_hub_download(NAME, "tokenizer.json"), os.path.join(OUT, "tokenizer.json"))
    shutil.copy(hf_hub_download(NAME, "LICENSE"), os.path.join(OUT, "LICENSE"))
    print("保存:", OUT)


if __name__ == "__main__":
    main()
