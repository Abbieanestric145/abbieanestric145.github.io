import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import time
from datetime import date, datetime, timedelta
from pathlib import Path

from fastapi import Depends, FastAPI, Header, HTTPException
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, field_validator

DB = os.environ.get("DB_PATH", "booking.db")
ADMIN_PASSWORD = os.environ.get("ADMIN_PASSWORD", "admin123")
SECRET = os.environ.get("SECRET_KEY", secrets.token_hex(16)).encode()
FRONT = Path(__file__).resolve().parent.parent / "frontend"
DEFAULT = {
    "name": "Booking Platform",
    "services": ["Consultation", "Check-up", "Follow-up"],
    "start": 9,
    "end": 17,
    "closed": [5],
    "days_ahead": 14,
}

app = FastAPI(title="Booking Platform")


def db():
    conn = sqlite3.connect(DB)
    conn.row_factory = sqlite3.Row
    return conn


def init():
    with db() as c:
        c.executescript(
            """
            CREATE TABLE IF NOT EXISTS bookings(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              code TEXT UNIQUE NOT NULL,
              service TEXT NOT NULL,
              day TEXT NOT NULL,
              hour INTEGER NOT NULL,
              name TEXT NOT NULL,
              phone TEXT NOT NULL,
              created TEXT DEFAULT CURRENT_TIMESTAMP,
              UNIQUE(day, hour)
            );
            CREATE TABLE IF NOT EXISTS settings(
              key TEXT PRIMARY KEY,
              value TEXT NOT NULL
            );
            """
        )


init()


def get_cfg():
    with db() as c:
        row = c.execute("SELECT value FROM settings WHERE key='config'").fetchone()
    return {**DEFAULT, **(json.loads(row["value"]) if row else {})}


def sign(exp: str) -> str:
    return hmac.new(SECRET, exp.encode(), hashlib.sha256).hexdigest()


def make_token() -> str:
    exp = str(int(time.time()) + 8 * 3600)
    return f"{exp}.{sign(exp)}"


def admin(authorization: str = Header("")):
    try:
        exp, sig = authorization.removeprefix("Bearer ").split(".")
        if hmac.compare_digest(sig, sign(exp)) and int(exp) > time.time():
            return
    except ValueError:
        pass
    raise HTTPException(401, "unauthorized")


class BookingIn(BaseModel):
    service: str
    day: str
    hour: int
    name: str
    phone: str

    @field_validator("name")
    @classmethod
    def check_name(cls, v):
        v = v.strip()
        if not 2 <= len(v) <= 60:
            raise ValueError("bad_name")
        return v

    @field_validator("phone")
    @classmethod
    def check_phone(cls, v):
        v = re.sub(r"[\s\-]", "", v)
        if not re.fullmatch(r"\+?\d{8,15}", v):
            raise ValueError("bad_phone")
        return v


class Config(BaseModel):
    name: str
    services: list[str]
    start: int
    end: int
    closed: list[int]
    days_ahead: int = 14

    @field_validator("end")
    @classmethod
    def check_hours(cls, v, info):
        if not 0 <= info.data.get("start", 0) < v <= 24:
            raise ValueError("bad_hours")
        return v


class Login(BaseModel):
    password: str


def weekday_js(d: date) -> int:
    return (d.weekday() + 1) % 7


@app.get("/api/config")
def config():
    return get_cfg()


@app.get("/api/slots")
def slots(day: str):
    with db() as c:
        rows = c.execute("SELECT hour FROM bookings WHERE day=?", (day,)).fetchall()
    return {"taken": [r["hour"] for r in rows]}


@app.post("/api/bookings", status_code=201)
def book(b: BookingIn):
    cfg = get_cfg()
    try:
        d = date.fromisoformat(b.day)
    except ValueError:
        raise HTTPException(400, "bad_date")
    now = datetime.now()
    if b.service not in cfg["services"]:
        raise HTTPException(400, "service_missing")
    if not cfg["start"] <= b.hour < cfg["end"] or weekday_js(d) in cfg["closed"]:
        raise HTTPException(400, "outside_hours")
    too_far = d > now.date() + timedelta(days=cfg["days_ahead"])
    past = d < now.date() or (d == now.date() and b.hour <= now.hour)
    if too_far or past:
        raise HTTPException(400, "cannot_book")
    code = secrets.token_urlsafe(6)
    try:
        with db() as c:
            c.execute(
                "INSERT INTO bookings(code,service,day,hour,name,phone) VALUES(?,?,?,?,?,?)",
                (code, b.service, b.day, b.hour, b.name, b.phone),
            )
    except sqlite3.IntegrityError:
        raise HTTPException(409, "slot_taken")
    return {"code": code, **b.model_dump()}


@app.delete("/api/bookings/{code}")
def cancel(code: str):
    with db() as c:
        n = c.execute("DELETE FROM bookings WHERE code=?", (code,)).rowcount
    if not n:
        raise HTTPException(404, "not_found")
    return {"ok": True}


@app.post("/api/admin/login")
def login(p: Login):
    if not hmac.compare_digest(p.password, ADMIN_PASSWORD):
        raise HTTPException(401, "bad_password")
    return {"token": make_token()}


@app.get("/api/admin/bookings", dependencies=[Depends(admin)])
def all_bookings():
    with db() as c:
        rows = c.execute(
            "SELECT id,code,service,day,hour,name,phone FROM bookings WHERE day>=? ORDER BY day,hour",
            (date.today().isoformat(),),
        ).fetchall()
    return [dict(r) for r in rows]


@app.delete("/api/admin/bookings/{bid}", dependencies=[Depends(admin)])
def admin_cancel(bid: int):
    with db() as c:
        c.execute("DELETE FROM bookings WHERE id=?", (bid,))
    return {"ok": True}


@app.put("/api/admin/config", dependencies=[Depends(admin)])
def save_cfg(cfg: Config):
    if not cfg.services or len(cfg.closed) >= 7:
        raise HTTPException(400, "bad_config")
    with db() as c:
        c.execute(
            "INSERT INTO settings(key,value) VALUES('config',?) "
            "ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            (json.dumps(cfg.model_dump(), ensure_ascii=False),),
        )
    return cfg


app.mount("/", StaticFiles(directory=FRONT, html=True), name="static")
