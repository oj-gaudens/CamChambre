#!/usr/bin/env python3
"""CamChambre - camera de surveillance : flux live + detection mouvement/visage + notif ntfy."""
import os, sys, secrets, time, threading, datetime
import cv2, requests
from flask import Flask, Response, request, jsonify, send_from_directory, render_template_string

CAM_INDEX = int(os.getenv("CAM_INDEX", "0"))
HOST      = os.getenv("HOST", "0.0.0.0")
PORT      = int(os.getenv("PORT", "8085"))
USER      = os.getenv("CAM_USER", "admin")
PASSWORD  = os.getenv("CAM_PASS", "")
NTFY_URL  = os.getenv("NTFY_URL", "http://127.0.0.1:8090/chambre")
MIN_AREA  = int(os.getenv("MIN_AREA", "1200"))   # sensibilite (plus petit = plus sensible)
COOLDOWN  = int(os.getenv("COOLDOWN", "60"))     # secondes entre 2 notifications
CAPTURE_COOLDOWN = int(os.getenv("CAPTURE_COOLDOWN", "10"))  # secondes entre 2 photos/enregistrements
CONFIRM   = int(os.getenv("CONFIRM_FRAMES", "2"))# frames consecutives avec mouvement
TELEGRAM_TOKEN = os.getenv("TELEGRAM_TOKEN", "")
TELEGRAM_CHAT_IDS = [c.strip() for c in os.getenv("TELEGRAM_CHAT_IDS", "").split(",") if c.strip()]
SNAP_DIR  = os.path.join(os.path.dirname(os.path.abspath(__file__)), "snapshots")
os.makedirs(SNAP_DIR, exist_ok=True)

if len(PASSWORD) < 8 or PASSWORD.lower() in ("changeme", "password", "motdepasse", "azerty123"):
    sys.exit("CAM_PASS manquant ou trop faible (8 caracteres minimum). Lance ./setup.sh pour generer le fichier .env")

app = Flask(__name__)
state = {"jpeg": None, "armed": True, "motion": False, "face": False,
         "last_alert": 0, "last_capture": 0, "last_face": 0, "last_alert_txt": "aucune", "cam_ok": False}
lock = threading.Lock()
face_cascade = cv2.CascadeClassifier(cv2.data.haarcascades + "haarcascade_frontalface_default.xml")

SUPABASE_URL = os.getenv("SUPABASE_URL", "").rstrip("/")
SUPABASE_KEY = os.getenv("SUPABASE_KEY", "")          # cle service_role (reste sur le serveur)
SUPABASE_TABLE = os.getenv("SUPABASE_TABLE", "passages")
SUPABASE_BUCKET = os.getenv("SUPABASE_BUCKET", "snapshots")

def supabase_save(name, jpeg_bytes, msg, face):
    """Upload la capture dans Storage puis insere une ligne dans la table."""
    if not SUPABASE_URL or not SUPABASE_KEY:
        return
    h = {"apikey": SUPABASE_KEY}
    if SUPABASE_KEY.startswith("eyJ"):  # ancienne cle JWT (service_role) ; les cles sb_secret_ n'ont pas de Bearer
        h["Authorization"] = f"Bearer {SUPABASE_KEY}"
    path = None
    for attempt in range(3):
        try:
            if jpeg_bytes and path is None:
                r = requests.post(f"{SUPABASE_URL}/storage/v1/object/{SUPABASE_BUCKET}/{name}",
                                  headers={**h, "Content-Type": "image/jpeg"}, data=jpeg_bytes, timeout=15)
                if r.ok:
                    path = f"{SUPABASE_BUCKET}/{name}"
                else:
                    print("[supabase] storage:", r.status_code, r.text)
            r = requests.post(f"{SUPABASE_URL}/rest/v1/{SUPABASE_TABLE}",
                              headers={**h, "Content-Type": "application/json", "Prefer": "return=minimal"},
                              json={"detected_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                                    "message": msg, "face_detected": bool(face), "snapshot_path": path},
                              timeout=15)
            if r.ok:
                return
            print("[supabase] insert:", r.status_code, r.text)
        except Exception as e:
            print("[supabase] erreur:", e)
        time.sleep(3)

def telegram_send(text):
    if not TELEGRAM_TOKEN or not TELEGRAM_CHAT_IDS:
        return
    for cid in TELEGRAM_CHAT_IDS:
        try:
            r = requests.post(f"https://api.telegram.org/bot{TELEGRAM_TOKEN}/sendMessage",
                              data={"chat_id": cid, "text": text}, timeout=20)
            if not r.ok:
                print("[telegram]", r.status_code, r.text)
        except Exception as e:
            print("[telegram] erreur:", e)

def dashboard_url():
    try:
        ref = SUPABASE_URL.split("//")[1].split(".")[0]
        return f"https://supabase.com/dashboard/project/{ref}/editor"
    except Exception:
        return "https://supabase.com/dashboard"

def notify(frame, face, push):
    """Capture + ligne Supabase a chaque detection ; notification texte seulement si push=True."""
    ts = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    name = f"alerte_{ts}.jpg"
    ok, buf = cv2.imencode(".jpg", frame)
    jpeg = buf.tobytes() if ok else None
    if jpeg:
        with open(os.path.join(SNAP_DIR, name), "wb") as f:
            f.write(jpeg)
    msg = "Visage detecte dans la chambre" if face else "Mouvement detecte dans la chambre"
    threading.Thread(target=supabase_save, args=(name, jpeg, msg, face), daemon=True).start()
    if push:
        texte = "Quelqu'un est dans ta chambre - vérifie l'image sur Supabase"
        try:
            requests.post(NTFY_URL, data=texte.encode("utf-8"), timeout=8, headers={
                "Title": "ALERTE CHAMBRE", "Priority": "urgent", "Tags": "rotating_light",
                "Click": dashboard_url()})
        except Exception as e:
            print("[ntfy] erreur:", e)
        telegram_send(texte)
    with lock:
        state["last_alert_txt"] = f"{datetime.datetime.now():%d/%m %H:%M:%S} - {msg}" + (" (notif)" if push else "")

def capture_loop():
    fgbg = cv2.createBackgroundSubtractorMOG2(history=300, varThreshold=24, detectShadows=False)
    kernel = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5))
    cap, warm, streak, avg = None, 0, 0, None
    while True:
        if cap is None or not cap.isOpened():
            cap = cv2.VideoCapture(CAM_INDEX, cv2.CAP_V4L2)
            cap.set(cv2.CAP_PROP_FOURCC, cv2.VideoWriter_fourcc(*"MJPG"))
            cap.set(cv2.CAP_PROP_FRAME_WIDTH, 640)
            cap.set(cv2.CAP_PROP_FRAME_HEIGHT, 480)
            warm, avg = 0, None
        ok, frame = cap.read()
        if not ok:
            state["cam_ok"] = False
            cap.release(); cap = None
            time.sleep(2); continue
        state["cam_ok"] = True
        gray = cv2.GaussianBlur(cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY), (5, 5), 0)
        mask_fast = fgbg.apply(frame)          # mouvements rapides
        if avg is None:
            avg = gray.astype("float32")
        warm += 1
        moving, face_found = False, False
        if warm > 60:  # laisse le fond et l'exposition se calibrer
            _, mask_fast = cv2.threshold(mask_fast, 200, 255, cv2.THRESH_BINARY)
            delta = cv2.absdiff(gray, cv2.convertScaleAbs(avg))   # mouvements lents (reference qui bouge doucement)
            _, mask_slow = cv2.threshold(delta, 25, 255, cv2.THRESH_BINARY)
            mask = cv2.dilate(cv2.erode(cv2.bitwise_or(mask_fast, mask_slow), kernel, iterations=1), kernel, iterations=2)
            cnts, _ = cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
            for c in cnts:
                if cv2.contourArea(c) >= MIN_AREA:
                    moving = True
                    x, y, w, h = cv2.boundingRect(c)
                    cv2.rectangle(frame, (x, y), (x + w, y + h), (0, 255, 0), 2)
            if moving:
                faces = face_cascade.detectMultiScale(gray, 1.2, 5, minSize=(50, 50))
                for (x, y, w, h) in faces:
                    cv2.rectangle(frame, (x, y), (x + w, y + h), (0, 0, 255), 2)
                    cv2.putText(frame, "VISAGE", (x, y - 8), cv2.FONT_HERSHEY_SIMPLEX, 0.6, (0, 0, 255), 2)
                face_found = len(faces) > 0
        cv2.accumulateWeighted(gray, avg, 0.05 if warm <= 60 else 0.01)
        streak = streak + 1 if moving else 0
        cv2.putText(frame, datetime.datetime.now().strftime("%d/%m/%Y %H:%M:%S"), (10, 20),
                    cv2.FONT_HERSHEY_SIMPLEX, 0.55, (255, 255, 255), 1)
        now = time.time()
        if state["armed"] and streak >= CONFIRM:
            do_face = face_found and now - state["last_face"] > CAPTURE_COOLDOWN
            do_motion = now - state["last_capture"] > CAPTURE_COOLDOWN
            if do_face or do_motion:
                push = now - state["last_alert"] > COOLDOWN
                if push:
                    state["last_alert"] = now
                if do_face:
                    state["last_face"] = now
                state["last_capture"] = now
                threading.Thread(target=notify, args=(frame.copy(), face_found, push), daemon=True).start()
        ok, buf = cv2.imencode(".jpg", frame, [cv2.IMWRITE_JPEG_QUALITY, 70])
        with lock:
            state["jpeg"] = buf.tobytes() if ok else state["jpeg"]
            state["motion"], state["face"] = moving, face_found

@app.before_request
def auth():
    a = request.authorization
    if not a or not secrets.compare_digest(a.username or "", USER) or not secrets.compare_digest(a.password or "", PASSWORD):
        return Response("Auth requise", 401, {"WWW-Authenticate": 'Basic realm="CamChambre"'})

def mjpeg():
    while True:
        with lock:
            j = state["jpeg"]
        if j:
            yield b"--frame\r\nContent-Type: image/jpeg\r\n\r\n" + j + b"\r\n"
        time.sleep(0.07)

PAGE = """<!doctype html><html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>CamChambre</title>
<style>body{background:#111;color:#eee;font-family:sans-serif;text-align:center;margin:0;padding:12px}
img{max-width:100%;border-radius:8px}button{padding:10px 18px;font-size:16px;border:0;border-radius:6px;margin:6px}
.on{background:#2e7d32;color:#fff}.off{background:#c62828;color:#fff}a{color:#6cf}</style></head><body>
<h2>Camera chambre</h2><img src="/stream"><p id="st">...</p>
<button id="b" onclick="tog()">...</button>
<p><a href="/snapshots">Voir les captures d'alertes</a></p>
<script>
async function refresh(){const r=await fetch('/status');const s=await r.json();
document.getElementById('st').innerText=(s.cam_ok?'Camera OK':'CAMERA HS')+' | '+(s.motion?'MOUVEMENT':'calme')+(s.face?' + visage':'')+' | derniere alerte: '+s.last_alert;
const b=document.getElementById('b');b.innerText=s.armed?'Alarme ACTIVE (cliquer pour couper)':'Alarme COUPEE (cliquer pour activer)';b.className=s.armed?'on':'off';}
async function tog(){await fetch('/toggle',{method:'POST'});refresh();}
refresh();setInterval(refresh,2000);</script></body></html>"""

@app.route("/")
def index(): return render_template_string(PAGE)
@app.route("/stream")
def stream(): return Response(mjpeg(), mimetype="multipart/x-mixed-replace; boundary=frame")
@app.route("/status")
def status():
    return jsonify(armed=state["armed"], motion=state["motion"], face=state["face"],
                   cam_ok=state["cam_ok"], last_alert=state["last_alert_txt"])
@app.route("/toggle", methods=["POST"])
def toggle():
    state["armed"] = not state["armed"]; return jsonify(armed=state["armed"])
@app.route("/snapshots")
def snaps():
    files = sorted(os.listdir(SNAP_DIR), reverse=True)[:60]
    return "<body style='background:#111;color:#eee;font-family:sans-serif'><h3>Alertes</h3>" + \
           "".join(f"<p><a style='color:#6cf' href='/snap/{f}'>{f}</a></p>" for f in files)
@app.route("/snap/<path:f>")
def snap(f): return send_from_directory(SNAP_DIR, f)

if __name__ == "__main__":
    threading.Thread(target=capture_loop, daemon=True).start()
    app.run(host=HOST, port=PORT, threaded=True)
