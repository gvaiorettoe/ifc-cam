"""pytest 装配：把 server/ 放上 sys.path，并在导入 app.main 之前钉死开发模式环境。"""
import os
import sys

os.environ.setdefault("IFC_DEV_MODE", "1")        # 开启 apple/iap stub 与 devCode 下发
os.environ.setdefault("IFC_DB_PATH", ":memory:")  # 模块级 app = create_app() 不落盘
os.environ.setdefault("IFC_JWT_SECRET", "test-secret")

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
