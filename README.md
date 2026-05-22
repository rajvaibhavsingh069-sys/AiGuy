# AI Neuron RAG App

This project turns the original local restaurant-review RAG demo into a mobile app concept.

## Structure

- `backend/` - FastAPI service that retrieves relevant review memories and asks Ollama for an answer.
- `mobile/` - Flutter app with a transparent neuron-style interface.
- `backend/memory_store.json` - created automatically when you add CSV/TXT/pasted memories.

## Run The Backend

```powershell
cd backend
pip install -r requirements.txt
uvicorn app:app --reload --host 0.0.0.0 --port 8000
```

Optional, for stronger generated answers:

```powershell
ollama pull llama3.2
```

If Ollama is unavailable, the backend still returns a local evidence-based answer.

## Add More Knowledge

Use the app header buttons:

- note icon - paste normal text, notes, product info, or reviews.
- upload icon - upload `.csv`, `.txt`, or `.md`.

CSV import understands columns such as:

```csv
Title,Review,Rating,Date
Battery test,The battery lasts two days but charges slowly,4,2026-05-22
```

This adds knowledge to the retriever. It is not fine-tuning the model weights; it is teaching the app new searchable memory.

## Run The Flutter App

```powershell
cd mobile
flutter run
```

The mobile app expects the API at `http://127.0.0.1:8000`.
For Android emulator, it automatically uses `http://10.0.2.2:8000`.
