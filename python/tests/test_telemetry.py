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
