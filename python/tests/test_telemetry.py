import unittest
from test_sdk import config
from pystone_analytics.policy import PolicyEngine, PolicyError
class TelemetryTests(unittest.TestCase):
 def test_page_rules(self):
  p=PolicyEngine(config())
  data=dict(page_id="123e4567-e89b-42d3-a456-426614174000",snapshot_seq=1,visible_ms=1000,active_ms=500,depth_pct=50,page_key="zh:home",synthetic=False,game_available=True,scrolled=False)
  p.create_event("page_summary",data,None)
  for patch in [dict(active_ms=1001),dict(visible_ms=True),dict(depth_pct=101),dict(synthetic=True),dict(entry_domain="https://outside.test/private"),dict(snapshot_seq=0)]:
   with self.assertRaises(PolicyError): p.create_event("page_summary",dict(data,**patch),None)

class InteractionSequenceTests(unittest.TestCase):
    def test_optional_bounded_action_sequence(self):
        policy = PolicyEngine(config())
        action = dict(page_id="123e4567-e89b-42d3-a456-426614174000",
                      action_id="123e4567-e89b-42d3-a456-426614174001",
                      action="search", result_count=1, synthetic=False)
        policy.create_event("blog_interaction", action, None)
        for seq in (1, 1_000_000):
            policy.create_event("blog_interaction", dict(action, action_seq=seq), None)
        for seq in (0, -1, 1_000_001, 1.5, "1", True, None):
            with self.subTest(seq=seq), self.assertRaises(PolicyError):
                policy.create_event("blog_interaction", dict(action, action_seq=seq), None)
