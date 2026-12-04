import unittest
from unittest.mock import patch

from backend.app import app


class NotesTest(unittest.TestCase):
    def setUp(self):
        self.client = app.test_client()

    def test_health(self):
        response = self.client.get("/health")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.get_json()["status"], "ok")

    @patch("backend.app.get_db_connection")
    def test_blank_note_is_rejected_before_accessing_database(self, connect):
        response = self.client.post("/api/notes", json={"text": " "})
        self.assertEqual(response.status_code, 400)
        connect.assert_not_called()


if __name__ == "__main__":
    unittest.main()
