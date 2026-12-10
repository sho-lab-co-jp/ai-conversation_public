#!/usr/bin/env python3
"""昭和の黒電話のベル音を合成し、通知用の .caf を書き出す。

使い方:
    python3 scripts/make-kurodenwa-ring.py App/incoming-call.caf

しくみ:
- 日本の呼出信号は 16Hz・1秒鳴って2秒休む。これに合わせて鳴らす。
- 打鈴子は 16Hz で往復し、大小2つのゴングを交互に叩く（1秒に32打）。
- ゴングは金属の鳴り（倍音が整数倍でない）を、減衰する共振の重ね合わせで作る。
- 叩いた瞬間の「チッ」という金属音、ベークライトの筐体の鳴り、部屋の響きを少し足す。
- iOS の通知音は30秒まで。9回鳴らして約27秒にする。

numpy と scipy を使う。.caf への変換は macOS の afconvert。
"""

import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, fftconvolve, lfilter, sosfilt

SR = 44100
RING_ON = 1.0  # 秒
RING_OFF = 2.0  # 秒
RING_COUNT = 9
RINGER_HZ = 16.0  # 日本の呼出信号の周波数
TAIL = 2.5  # 最後のベルの余韻（秒）

rng = np.random.default_rng(1962)  # 600形電話機の年。毎回同じ音にする。

# ゴングの鳴り: (周波数Hz, 強さ, 残響が -60dB になるまでの秒)
# 小さいゴングは大きいゴングより少し高い。2つの音程差でジリジリした濁りが出る。
GONG_BIG = [
    (1088.0, 1.00, 1.9),
    (2632.0, 0.80, 1.3),
    (3710.0, 0.55, 0.95),
    (4987.0, 0.38, 0.70),
    (6820.0, 0.20, 0.45),
    (8410.0, 0.10, 0.30),
]
GONG_SMALL = [
    (1213.0, 0.95, 1.7),
    (2905.0, 0.85, 1.2),
    (4118.0, 0.50, 0.85),
    (5560.0, 0.34, 0.60),
    (7470.0, 0.18, 0.40),
    (9120.0, 0.08, 0.25),
]
# ベークライトの筐体の鳴り（低めで短い）
BODY = [
    (410.0, 0.30, 0.10),
    (690.0, 0.22, 0.08),
    (1530.0, 0.10, 0.05),
]


def resonate(excitation: np.ndarray, freq: float, t60: float) -> np.ndarray:
    """2次の共振フィルタ。インパルスを入れると、freq で鳴って t60 秒で -60dB まで減る。"""
    r = 10.0 ** (-3.0 / (t60 * SR))
    w = 2.0 * np.pi * freq / SR
    return lfilter([1.0 - r], [1.0, -2.0 * r * np.cos(w), r * r], excitation)


def mode_bank(excitation: np.ndarray, modes, detune_hz: float) -> np.ndarray:
    """各モードを、わずかにずらした2つの共振に分ける。うなりで金属らしい揺らぎが出る。"""
    out = np.zeros_like(excitation)
    for freq, amp, t60 in modes:
        split = detune_hz * (0.6 + 0.8 * rng.random()) * (freq / 1000.0) ** 0.5
        out += amp * resonate(excitation, freq - split / 2, t60)
        out += amp * 0.8 * resonate(excitation, freq + split / 2, t60 * 0.9)
    return out


def strike_pulse(width_ms: float) -> np.ndarray:
    """打鈴子がゴングに当たる短い力の山（半周期の正弦）。"""
    n = max(2, int(SR * width_ms / 1000.0))
    return np.sin(np.linspace(0.0, np.pi, n))


def build() -> np.ndarray:
    total = int(SR * ((RING_COUNT - 1) * (RING_ON + RING_OFF) + RING_ON + TAIL))
    exc_big = np.zeros(total)
    exc_small = np.zeros(total)
    exc_click = np.zeros(total)
    exc_body = np.zeros(total)

    half_period = 1.0 / (2.0 * RINGER_HZ)  # 片側のゴングを叩いてから反対側までの時間
    for ring in range(RING_COUNT):
        start = ring * (RING_ON + RING_OFF)
        # 打鈴子は鳴り始めに少しずつ振れ幅が大きくなり、終わりで少し弱まる
        n_strikes = int(RING_ON / half_period)
        for k in range(n_strikes):
            t = start + k * half_period + rng.normal(0.0, 0.0012)
            if k == 0:
                t += 0.012  # 電流が入ってから最初に当たるまでの遅れ
            rise = 1.0 - np.exp(-(k + 1) / 2.2)
            fall = 1.0 if k < n_strikes - 3 else 0.85
            vel = rise * fall * (1.0 + rng.normal(0.0, 0.12))
            vel = max(0.05, vel)
            idx = int(t * SR)
            # 強く当たるほど接触時間が短く、高い倍音がよく出る
            pulse = strike_pulse(0.35 - 0.12 * min(vel, 1.0)) * vel
            target = exc_big if k % 2 == 0 else exc_small
            target[idx : idx + len(pulse)] += pulse
            exc_click[idx] += vel * (0.8 + 0.4 * rng.random())
            exc_body[idx] += vel

    big = mode_bank(exc_big, GONG_BIG, detune_hz=3.5)
    small = mode_bank(exc_small, GONG_SMALL, detune_hz=4.2)
    body = mode_bank(exc_body, BODY, detune_hz=1.0)

    # 叩いた瞬間の「チッ」。高い帯域のノイズをごく短く出す。
    click_len = int(SR * 0.004)
    click_env = np.exp(-np.linspace(0.0, 6.0, click_len)) * rng.normal(0.0, 1.0, click_len)
    click = fftconvolve(exc_click, click_env)[:total]
    sos = butter(4, [2500.0, 9000.0], btype="band", fs=SR, output="sos")
    click = sosfilt(sos, click)

    def norm(x):
        return x / (np.max(np.abs(x)) + 1e-12)

    dry = norm(big + small) * 1.0 + norm(body) * 0.10 + norm(click) * 0.16

    # 茶の間くらいの短い響き
    ir_len = int(SR * 0.45)
    ir_t = np.arange(ir_len) / SR
    ir = rng.normal(0.0, 1.0, ir_len) * np.exp(-6.9 * ir_t / 0.40)
    ir[: int(SR * 0.006)] = 0.0  # 直接音のあとに少し遅れて返ってくる
    ir = sosfilt(butter(2, 5000.0, btype="low", fs=SR, output="sos"), ir)
    ir /= np.sqrt(np.sum(ir**2))
    wet = fftconvolve(dry, ir)[:total]
    mix = dry + 0.22 * norm(wet) * np.max(np.abs(dry))

    # 余計な低域を切り、軽く頭を抑えてから -1dBFS にそろえる
    mix = sosfilt(butter(2, 180.0, btype="high", fs=SR, output="sos"), mix)
    mix = np.tanh(1.6 * mix / np.max(np.abs(mix))) / np.tanh(1.6)
    fade = int(SR * 0.3)
    mix[-fade:] *= np.linspace(1.0, 0.0, fade)
    return mix / np.max(np.abs(mix)) * 10 ** (-1.0 / 20.0)


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit("使い方: make-kurodenwa-ring.py <出力先.caf>")
    out = Path(sys.argv[1])
    audio = build()
    pcm = np.clip(audio * 32767.0, -32768, 32767).astype(np.int16)
    with tempfile.TemporaryDirectory() as tmp:
        wav = Path(tmp) / "ring.wav"
        wavfile.write(wav, SR, pcm)
        subprocess.run(
            ["afconvert", "-f", "caff", "-d", "LEI16@44100", "-c", "1", str(wav), str(out)],
            check=True,
        )
    print(f"{out}: {len(pcm) / SR:.1f} 秒")


if __name__ == "__main__":
    main()
