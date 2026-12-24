"""开源版不含这个入口：保持未启用，不触发端口重试"""

DEFAULT_PORT = 8768


def remote_allowed():
    return False


class Gate:
    status = "未启用"
    included = False
    stopped = True

    def __init__(self, route, host_name):
        self.relay = None
        self.keys = None   # 没有小程序通道的长期密钥：电脑之间经中继（peerrelay.py）不可用

    def start(self, host, port):
        pass

    def start_secure(self, host, port, cert, key):
        pass

    def stop(self):
        pass


class RelayLink:
    def __init__(self, gate, relay):
        pass

    def start(self):
        pass

    def stop(self):
        pass
