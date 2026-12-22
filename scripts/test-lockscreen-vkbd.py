import importlib.machinery
import importlib.util
import os
import pathlib
import tempfile
import unittest
from unittest.mock import patch

source = pathlib.Path(__file__).resolve().parents[1] / "rootfs/caihong/usr/local/sbin/caihong-lockscreen-vkbd"
loader = importlib.machinery.SourceFileLoader("helper", str(source))
spec = importlib.util.spec_from_loader(loader.name, loader)
helper = importlib.util.module_from_spec(spec)
loader.exec_module(helper)

class Lifecycle(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.env = patch.dict(os.environ, {"XDG_STATE_HOME": self.tmp.name, "XDG_RUNTIME_DIR": self.tmp.name + "/runtime"})
        self.env.start()
        self.cur = "/usr/share/applications/org.fcitx.Fcitx5.desktop"
        self.original = self.cur
        self.calls = []
        self.read = patch.object(helper, "read_input_method", lambda: self.cur)
        self.read.start()
        def apply(bus, desktop):
            self.calls.append(desktop)
            self.cur = desktop
        self.apply = patch.object(helper, "apply_input_method", apply)
        self.apply.start()
    def tearDown(self):
        self.apply.stop()
        self.read.stop()
        self.env.stop()
        self.tmp.cleanup()
    def test_lock_unlock_restart(self):
        helper.reconcile(None, True)
        self.assertEqual(self.cur, helper.PLASMA_KB_DESKTOP)
        self.assertEqual(helper.read_saved(), self.original)
        # Runtime directory may disappear; original journal stays in user state.
        os.environ["XDG_RUNTIME_DIR"] = self.tmp.name + "/new-runtime"
        helper.reconcile(None, True)
        self.assertEqual(helper.read_saved(), self.original)
        helper.reconcile(None, False)
        self.assertEqual(self.cur, self.original)
        self.assertIsNone(helper.read_saved())
    def test_already_stock_does_not_create_journal(self):
        self.cur = helper.PLASMA_KB_DESKTOP
        helper.reconcile(None, True)
        helper.reconcile(None, False)
        self.assertIsNone(helper.read_saved())
        self.assertEqual(self.calls, [])
    def test_apply_failure_keeps_journal(self):
        with patch.object(helper, "apply_input_method", side_effect=RuntimeError("failure")):
            with self.assertRaises(RuntimeError):
                helper.reconcile(None, True)
        self.assertEqual(self.cur, self.original)
        self.assertEqual(helper.read_saved(), self.original)
        helper.reconcile(None, True)
        with patch.object(helper, "apply_input_method", side_effect=RuntimeError("failure")):
            with self.assertRaises(RuntimeError):
                helper.reconcile(None, False)
        self.assertEqual(helper.read_saved(), self.original)
        helper.reconcile(None, False)
        self.assertEqual(self.cur, self.original)
        self.assertIsNone(helper.read_saved())
    def test_journal_failure_aborts_switch(self):
        with patch.object(helper, "write_saved", side_effect=OSError("failure")):
            with self.assertRaises(OSError):
                helper.reconcile(None, True)
        self.assertEqual(self.cur, self.original)
        self.assertEqual(self.calls, [])
    def test_user_override_preserved(self):
        helper.reconcile(None, True)
        self.cur = "/usr/share/applications/custom.desktop"
        helper.reconcile(None, False)
        self.assertEqual(self.cur, "/usr/share/applications/custom.desktop")
        self.assertIsNone(helper.read_saved())
    def test_disabled_input_method_restored(self):
        self.cur = ""
        helper.reconcile(None, True)
        self.assertEqual(helper.read_saved(), "")
        helper.reconcile(None, False)
        self.assertEqual(self.cur, "")
        self.assertIsNone(helper.read_saved())

if __name__ == "__main__":
    unittest.main()
