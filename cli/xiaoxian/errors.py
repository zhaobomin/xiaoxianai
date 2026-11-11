"""统一错误类型与退出码。

退出码约定（方便在脚本里 if 判断）：

===  =========================================================
0    成功
1    未分类错误
2    用法错误 / 参数不合法
3    登录态问题（未提供 token、token 过期、验证码错误）
4    上游能力受限（越权、未绑定、接口不支持）
5    网络或上游服务错误（超时、5xx、限流重试耗尽）
===  =========================================================
"""


class XiaoxianError(Exception):
    """所有本工具错误的基类。"""

    exit_code = 1
    hint = ""

    def __init__(self, message, *, hint=None, code=None):
        super().__init__(message)
        self.message = message
        if hint is not None:
            self.hint = hint
        self.code = code

    def __str__(self):
        text = self.message
        if self.code is not None:
            text = f"[{self.code}] {text}"
        if self.hint:
            text = f"{text}\n提示：{self.hint}"
        return text


class UsageError(XiaoxianError):
    exit_code = 2


class SessionMissing(XiaoxianError):
    exit_code = 3
    hint = "先运行 `cli/xx login`，或用 --token / --token-file / XX_TOKEN 提供 access_token。"


class SessionExpired(XiaoxianError):
    exit_code = 3
    hint = "会话已失效，重新运行 `cli/xx login --username <账号>`。"


class CaptchaRejected(XiaoxianError):
    exit_code = 3
    hint = "验证码不正确或已过期，重新运行 `cli/xx login` 再试一次。"


class BadRequest(XiaoxianError):
    """上游返回 400xxx 参数类错误。"""

    exit_code = 2


class UpstreamUnavailable(XiaoxianError):
    exit_code = 5


class RateLimited(UpstreamUnavailable):
    pass


class AccessDenied(XiaoxianError):
    """上游明确表示当前账号无权读取该学生数据。

    实测触发方式：student_uuid 不属于当前家长账号时，``/parentmobile/*``
    返回 ``{"errcode": 400007, "errmsg": "学生数据不存在"}``。
    """

    exit_code = 4
    hint = (
        "上游只允许读取已绑定到当前家长账号的学生。"
        "本工具不会调用 /parents/students/bind 去绑定别人的孩子——那是冒用监护人身份。"
    )


class CapabilityUnavailable(XiaoxianError):
    """接口存在，但当前上游实现下走不通（例如缺少数字 school_id）。"""

    exit_code = 4


class NotFound(XiaoxianError):
    """上游查无此对象（例如学生不存在）。"""

    exit_code = 4