"""回归：媒体 CLI 的错误分类与不可用引用处理（离线，不联网）。"""
import runpy
import unittest
from pathlib import Path


class MediaErrorTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tool = Path(__file__).resolve().parents[2] / 'tools/xiaoxian-media/xiaoxian-media'
        cls.m = runpy.run_path(str(tool), run_name='media_error_tests')

    def test_unknown_student_is_request_error_not_upstream(self):
        """学校返回 400007 时必须是"参数错误"（退出码 2），不能被当成接口不可用。"""
        with self.assertRaises(self.m['RequestMismatch']) as ctx:
            self.m['raise_for_error'](400007, '学生成绩数据不存在')
        self.assertEqual(ctx.exception.exit_code, 2)
        self.assertEqual(ctx.exception.code, 'REQUEST_UNKNOWN_STUDENT')
        self.assertTrue(ctx.exception.hint)

    def test_other_upstream_codes_stay_upstream(self):
        with self.assertRaises(self.m['UpstreamError']) as ctx:
            self.m['raise_for_error'](400002, '学校接口查无此对象。')
        self.assertEqual(ctx.exception.exit_code, 4)

    def test_unavailable_ref_is_parsed_and_skipped(self):
        Ref = self.m['Ref']
        raw = {'refId': 'question:c1:p1:1.1:stem', 'kind': 'question_stem',
               'paperKey': 'c1:p1', 'childId': 'c1', 'answerUID': 'p1',
               'questionNumber': '1.1', 'unavailable': True,
               'source': {'api': '/parentmobile/wrongdetails',
                          'params': {'answer_uid': 'p1', 'question_number': '1.1'}}}
        ref = self.m['parse_ref'](raw, 1)
        self.assertTrue(ref.valid, ref.errors)
        self.assertTrue(ref.unavailable)

    def test_unavailable_must_be_boolean(self):
        raw = {'refId': 'question:c1:p1:1.1:stem', 'kind': 'question_stem',
               'paperKey': 'c1:p1', 'childId': 'c1', 'answerUID': 'p1',
               'questionNumber': '1.1', 'unavailable': 'yes'}
        ref = self.m['parse_ref'](raw, 1)
        self.assertFalse(ref.valid)


if __name__ == '__main__':
    unittest.main()
