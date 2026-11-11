"""Regression: media job keys include child ID before paper ID (offline only)."""
import runpy
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch


class MediaJobTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tool = Path(__file__).resolve().parents[2] / 'tools/xiaoxian-media/xiaoxian-media'
        cls.module = runpy.run_path(str(tool), run_name='media_job_tests')

    def entry(self, kind, child='child-id'):
        return SimpleNamespace(ref=SimpleNamespace(
            kind=kind, child_id=child, answer_uid='paper-id',
            question_number='2.3', page=1))

    def test_paper_job_uses_paper_id_not_child_id(self):
        client = Mock()
        client.fetch_paper_pages.return_value = []
        job, = self.module['group_jobs']([self.entry('paper_page')])
        self.module['run_job'](client, job, None)
        client.fetch_paper_pages.assert_called_once_with('paper-id')

    def test_question_job_uses_paper_id_and_question_number(self):
        client = Mock()
        client.fetch_question_detail.return_value = {}
        jobs = self.module['group_jobs']([
            self.entry('question_stem'), self.entry('question_answer')])
        self.assertEqual(len(jobs), 1)
        run_job = self.module['run_job']
        with patch.dict(run_job.__globals__, question_image_urls=lambda *args: []):
            run_job(client, jobs[0], None)
        client.fetch_question_detail.assert_called_once_with('paper-id', '2.3')

    def test_grouping_keeps_children_separate(self):
        entries = [self.entry('question_answer', child) for child in ('child-a', 'child-b')]
        self.assertEqual(len(self.module['group_jobs'](entries)), 2)


if __name__ == '__main__':
    unittest.main()
