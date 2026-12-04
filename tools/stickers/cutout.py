import sys, os, json
import numpy as np, cv2

def load_rgb(path):
    im = cv2.imread(path, cv2.IMREAD_UNCHANGED)
    if im.ndim == 3 and im.shape[2] == 4:
        a = im[:, :, 3:4].astype(np.float32) / 255
        im = (im[:, :, :3] * a + 255 * (1 - a)).astype(np.uint8)
    return im  # BGR

def keep_big(fg, ratio):
    n, lab, stats, _ = cv2.connectedComponentsWithStats(fg.astype(np.uint8), 8)
    if n <= 1: return fg
    areas = stats[1:, cv2.CC_STAT_AREA]; big = areas.max()
    keep = np.zeros(n, bool); keep[1:] = areas >= ratio * big
    return keep[lab]

def fill_holes(fg):
    h, w = fg.shape
    inv = (~fg).astype(np.uint8)
    pad = np.pad(inv, 1, constant_values=1)
    mask = np.zeros((h + 4, w + 4), np.uint8)
    cv2.floodFill(pad, mask, (0, 0), 2)
    outside = pad[1:-1, 1:-1] == 2
    return ~outside

def lineart(bgr, c):
    gray = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY)
    line = gray < c.get("thresh", 160)
    if "sat" in c:
        hsv = cv2.cvtColor(bgr, cv2.COLOR_BGR2HSV)
        line |= (hsv[:, :, 1] > c["sat"]) & (hsv[:, :, 2] < 250)
    k = c.get("dilate", 3)
    line_d = cv2.dilate(line.astype(np.uint8), np.ones((2 * k + 1, 2 * k + 1), np.uint8)) > 0
    free = ~line_d
    h, w = free.shape
    seeds = np.zeros_like(free)
    sides = c.get("sides", 0.55)
    seeds[0, :] = True
    seeds[: int(h * c.get("left", sides)), 0] = True
    seeds[: int(h * c.get("right", sides)), -1] = True
    if c.get("bottom", False):
        seeds[-1, :] = True
    if "bottom_x" in c:
        a, b = c["bottom_x"]
        seeds[-1, int(w * a):int(w * b)] = True
    n, lab = cv2.connectedComponents(free.astype(np.uint8), connectivity=4)
    ids = np.unique(lab[seeds & free]); ids = ids[ids != 0]
    bg = np.isin(lab, ids)
    fg = ~bg
    fg = keep_big(fg, c.get("keep", 0.02))
    if c.get("fillholes", True):
        fg = fill_holes(fg)
    t = c.get("tighten", 0)
    if t:
        fg = cv2.erode(fg.astype(np.uint8), np.ones((2 * t + 1, 2 * t + 1), np.uint8)) > 0
    return fg

def closefill(bgr, c):
    gray = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY)
    line = (gray < c.get("thresh", 170)).astype(np.uint8)
    k = c.get("close", 25)
    closed = cv2.morphologyEx(line, cv2.MORPH_CLOSE, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (k, k))) > 0
    if c.get("close_bottom", True):
        xs = np.where(closed[-1])[0]
        if len(xs): closed[-1, xs.min():xs.max() + 1] = True
    fg = keep_big(fill_holes(closed), 0.05)
    return fg

def darkbg(bgr, c):
    gray = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY)
    dark = (gray < c.get("thresh", 60)).astype(np.uint8)
    h, w = dark.shape
    n, lab = cv2.connectedComponents(dark, connectivity=8)
    border = np.concatenate([lab[0], lab[-1], lab[:, 0], lab[:, -1]])
    ids = np.unique(border[border != 0])
    bg = np.isin(lab, ids)
    fg = keep_big(~bg, c.get("keep", 0.02))
    return fill_holes(fg)

def grabcut(bgr, c):
    h, w = bgr.shape[:2]
    x0, y0, x1, y1 = [int(v) for v in c["rect"]]
    mask = np.zeros((h, w), np.uint8)
    bgd = np.zeros((1, 65), np.float64); fgd = np.zeros((1, 65), np.float64)
    cv2.grabCut(bgr, mask, (x0, y0, x1 - x0, y1 - y0), bgd, fgd, c.get("iters", 8), cv2.GC_INIT_WITH_RECT)
    fg = (mask == cv2.GC_FGD) | (mask == cv2.GC_PR_FGD)
    fg = keep_big(fg, c.get("keep", 0.05))
    return fill_holes(fg)

cfg = json.load(open(sys.argv[1])); src = sys.argv[2]; out = sys.argv[3]
for name, c in cfg.items():
    bgr = load_rgb(os.path.join(src, c["file"]))
    if "crop" in c:
        x0, y0, x1, y1 = c["crop"]; bgr = bgr[y0:y1, x0:x1]
    fg = {"lineart": lineart, "darkbg": darkbg, "grabcut": grabcut, "closefill": closefill}[c["method"]](bgr, c)
    a = cv2.GaussianBlur(fg.astype(np.float32), (3, 3), 0)
    rgba = cv2.cvtColor(bgr, cv2.COLOR_BGR2BGRA); rgba[:, :, 3] = (a * 255).astype(np.uint8)
    cv2.imwrite(os.path.join(out, name + ".png"), rgba)
    print(name, round(fg.mean(), 3))
