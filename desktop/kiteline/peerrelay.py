"""开源版不含电脑之间经中继连接：替身（同样的接口，隧道一律连不上；电脑之间照常直连——局域网、公网 IP、自己的组网）"""

PING_EVERY = 25
DEAD_AFTER = 75
NOT_INCLUDED = "此版本不支持经中继连接其他电脑，请填对方电脑的地址"


class NeedPro(OSError):
    pass


class RelayError(OSError):
    pass


class Tunnel:
    def __init__(self, relay_url, host_key, keys, pass_token, label=""):
        self.relay_url = relay_url
        self.host_key = host_key
        self.closed = True
        self.why = NOT_INCLUDED
        self.name = ""

    @property
    def alive(self):
        return False

    def connect(self, timeout=15):
        raise RelayError(NOT_INCLUDED)

    def close(self, why=""):
        pass


class TunnelConn:
    def __init__(self, tunnel, timeout):
        pass

    def request(self, method, target, body=None, headers=None):
        raise RelayError(NOT_INCLUDED)

    def getresponse(self):
        raise RelayError(NOT_INCLUDED)

    def close(self):
        pass


class Tunnels:
    def __init__(self, keys_of, pass_of):
        pass

    def ready(self, peer):
        return False, NOT_INCLUDED

    def get(self, peer, timeout=15):
        raise RelayError(NOT_INCLUDED)

    def drop(self, peer_id):
        pass

    def connected(self, peer_id):
        return False


def find_by_code(gateway, code):
    raise RelayError(NOT_INCLUDED)
