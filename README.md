# Booking Platform

Full-stack appointment booking. Python (FastAPI) + SQLite + JavaScript/CSS. Responsive, installable (PWA), with Arabic, French and English.

## Run
```
cd backend
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
ADMIN_PASSWORD="change-me" SECRET_KEY="long-random-string" uvicorn main:app --host 0.0.0.0 --port 8000
```
Open http://localhost:8000. Default admin password is `admin123`; change it before deploying.

## Languages
Texts live in `frontend/locales/{ar,fr,en}.json`. To add a language, add a JSON file with the same keys and register its code in `LOCALES` in `frontend/app.js` and in `frontend/sw.js`.

## API
GET /api/config, GET /api/slots?day=YYYY-MM-DD, POST /api/bookings, DELETE /api/bookings/{code},
POST /api/admin/login, GET|DELETE /api/admin/bookings, PUT /api/admin/config
