import sys, os, glob
import numpy as np, cv2

S, W, EDGE = 512, 14, 2          # canvas, white border width, gray rim width
MARGIN = W + EDGE + 8

def disk(r):
    return cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * r + 1, 2 * r + 1))

def render(path, out):
    im = cv2.imread(path, cv2.IMREAD_UNCHANGED)
    a = im[:, :, 3]
    ys, xs = np.where(a > 20)
    im = im[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    h, w = im.shape[:2]
    scale = (S - 2 * MARGIN) / max(h, w)
    im = cv2.resize(im, (max(1, round(w * scale)), max(1, round(h * scale))), interpolation=cv2.INTER_AREA if scale < 1 else cv2.INTER_CUBIC)
    h, w = im.shape[:2]
    canvas = np.zeros((S, S, 4), np.float32)
    y0, x0 = (S - h) // 2, (S - w) // 2
    subj = np.zeros((S, S, 4), np.float32)
    subj[y0:y0 + h, x0:x0 + w] = im.astype(np.float32) / 255
    sa = (subj[:, :, 3] > 0.35).astype(np.uint8)
    white = cv2.GaussianBlur(cv2.dilate(sa, disk(W)).astype(np.float32), (5, 5), 0)
    rim = cv2.GaussianBlur(cv2.dilate(sa, disk(W + EDGE)).astype(np.float32), (5, 5), 0)
    shadow = cv2.GaussianBlur(np.roll(rim, 4, axis=0), (0, 0), 4) * 0.28

    def over(dst, rgb, alpha):
        out_a = alpha + dst[:, :, 3] * (1 - alpha)
        for ch in range(3):
            num = rgb[ch] * alpha + dst[:, :, ch] * dst[:, :, 3] * (1 - alpha)
            dst[:, :, ch] = np.where(out_a > 0, num / np.maximum(out_a, 1e-6), 0)
        dst[:, :, 3] = out_a

    over(canvas, (0, 0, 0), shadow)
    over(canvas, (0.80, 0.80, 0.80), rim)          # BGR light gray rim
    over(canvas, (1, 1, 1), white)
    sub_rgb = [subj[:, :, c] for c in range(3)]
    over(canvas, sub_rgb, subj[:, :, 3])
    cv2.imwrite(out, np.clip(canvas * 255, 0, 255).astype(np.uint8))

src, dst = sys.argv[1], sys.argv[2]
for p in sorted(glob.glob(os.path.join(src, "*.png"))):
    render(p, os.path.join(dst, os.path.basename(p)))
    print(os.path.basename(p))
