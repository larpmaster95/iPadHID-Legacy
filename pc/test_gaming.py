import unittest
from gaming import GameInput, joystick_point, load_profiles

class Tests(unittest.TestCase):
    def setUp(self):
        self.messages=[]
        self.profile=next(iter(load_profiles().values()))
        self.game=GameInput(lambda s:self.messages.append(s) or True,self.profile)
    def test_diagonal(self):
        a=joystick_point({'w','d'},[.2,.8,.1,.1])
        self.assertAlmostEqual(a[0],.270710678)
        self.assertAlmostEqual(a[1],.729289322)
    def test_opposite(self):
        self.assertIsNone(joystick_point({'w','s'},[.2,.8,.1,.1]))
    def test_multitouch(self):
        self.game.key('w',True);self.game.key('space',True);self.game.camera(12,4,.001)
        self.assertEqual(set(self.game.active),{0,1,2})
        self.game.key('w',False);self.assertEqual(set(self.game.active),{1,2})
        self.game.release_camera();self.game.key('space',False)
        self.assertFalse(self.game.active)
    def test_release(self):
        self.game.key('w',True);self.game.key('w',False)
        self.assertTrue(self.messages[-1].startswith('T 0 0 '))
    def test_clear(self):
        self.game.key('w',True);self.game.clear();self.assertFalse(self.game.keys or self.game.active)

if __name__=='__main__':unittest.main()
