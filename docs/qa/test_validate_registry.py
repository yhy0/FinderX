import copy
import json
import unittest
from validate_registry import REGISTRY, validate

class RegistryTests(unittest.TestCase):
    def setUp(self):
        self.original=json.loads(REGISTRY.read_text(encoding='utf-8'))
        self.data=copy.deepcopy(self.original)

    def errors(self, previous=None):
        return '\n'.join(validate(self.data,previous=previous))

    def test_current_registry(self):
        self.assertEqual(self.errors(),'')

    def test_removed_feature_and_required_scenario(self):
        self.data['features'].pop()
        del self.data['features'][0]['scenarios']['cancel']
        self.assertIn('missing baseline IDs',self.errors())
        self.assertIn('missing scenario keys',self.errors())

    def test_declared_test_reference_cannot_be_invented(self):
        s=self.data['features'][0]['scenarios']['normal']
        s['evidence'][0]['test']='MotionLabTests.testNotActuallyDeclared'
        self.assertIn('missing test declaration',self.errors())

    def test_gap_cannot_claim_pass_or_mapping_without_evidence(self):
        s=self.data['features'][0]['scenarios']['error']
        s['status']='mapped'; s['gap']=''; s['evidence']=[]
        self.assertIn('status/evidence inconsistent',self.errors())
        self.assertIn('mapped requires audited assertion',self.errors())

    def test_baseline_evidence_cannot_be_silently_regressed(self):
        s=self.data['features'][0]['scenarios']['normal']
        s['status']='missing'; s['evidence']=[]
        self.assertIn('regressed without explicit reason',self.errors(self.original))

    def test_opt_in_cannot_omit_env(self):
        s=self.data['features'][0]['scenarios']['performance']; s['evidence'][0].pop('env')
        self.assertIn('opt-in must declare environment',self.errors())

    def test_cannot_claim_signed_entry_acceptance(self):
        self.data['features'][0]['entry_acceptance']['status']='passed'
        self.assertIn('cannot claim signed-app verification',self.errors())

    def test_signed_smoke_must_stay_environment_pending(self):
        f=next(f for f in self.data['features'] if f['id']=='platform_integration')
        h=f['entry_acceptance']['harnesses'][0]
        h['status']='passed'; h.pop('env')
        self.assertIn('harness cannot claim execution',self.errors())
        self.assertIn('harness requires environment gate',self.errors())
        f['entry_acceptance']['harnesses']=[]
        self.assertIn('signed-app smoke harness required',self.errors())

if __name__=='__main__': unittest.main()
