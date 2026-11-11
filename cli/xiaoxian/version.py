"""对外标识：版本号与 User-Agent。

不冒充浏览器、不冒充官方客户端；上游看到的是一个明确的自用脚本。
"""

from . import __version__

USER_AGENT = f"xiaoxian-cli/{__version__} (+personal use)"