# Nutrition estimates and health-data consent

## Calculation policy

Maintenance uses the existing NASEM 2023 age, sex-reference, height, weight
and physical-activity equations. The selected diet and goal never modify
those equations. The app declines estimates for unsupported sex-reference
inputs, incomplete profiles and users outside its supported age range.
The profile's general-estimate opt-in excludes pregnancy, breastfeeding and
clinician-directed calorie or fluid limits.

For an opted-in adult aged 19–64, maintenance is the maintenance goal target.
For a loss goal with BMI at least 25, the initial target is maintenance minus
600 kcal/day, provided the result exceeds 1,200 kcal/day. For a gain goal
with BMI 18.5 to below 25, it is maintenance plus 300 kcal/day. These are
conservative eligibility boundaries for general guidance, not a diagnosis.
Other profiles receive maintenance and maintenance-based macro ranges only.
No weight-change adjustment is made for adolescents. A clinician can assess
situations outside these boundaries. Energy needs change with weight and
activity, and a fixed difference does not predict a rate of weight change.

The NHS suggests around 600 kcal/day less for adults with overweight and
300–500 kcal/day extra for gradual gain. NICE reserves low-energy diets
(800–1,200 kcal/day) for supported specialist services. These sources do
not establish a personalized treatment plan. BMI is an imperfect screening
measure and thresholds may differ by population.

Macro ranges use the established AMDR percentages and 4 kcal/g for protein
and carbohydrate, 9 kcal/g for fat. Ages 16–18 use the 4–18 ranges. Ranges
are independent bounds, not a prescription to eat all upper bounds together.
They use the goal target when available, otherwise maintenance. No diet
label alters the ranges or establishes a medical protein requirement.
Vegan guidance takes precedence over vegetarian guidance. Gluten-free,
protein, fiber and digestibility preferences add relevant guidance in a
stable order. Conflicting high/low protein preferences are flagged. No diet
selection is required. Micronutrient messages concern food sources and
potential adequacy, without diagnosing deficiency or prescribing supplements.

Hydration calculations remain separate. The existing EFSA total-water
reference includes food and beverages; the separate weight-based fluid
estimate retains its existing eligibility and reference-weight restrictions.

## Consent and data lifecycle

Settings provides a separate withdrawal action. Authentication accounts,
recipes, shopping lists, meal plans and unrelated preferences are preserved.
The authenticated setHealthConsent callable first marks processing stopped,
increments a revision and removes health-profile fields. It deletes the
user's water records in revision-checked transactions. A failed cleanup
remains pending and can be retried in Settings. A new explicit grant clears
old health data before enabling processing. Users must re-enter their health
profile. Consent and policy acknowledgement remain separate fields.

Firestore rules prevent client changes to consent state and reject stale
health-profile revisions and water writes without current consent. Profile
snapshots synchronize the state across connected devices. Health listeners
and local hydration state are stopped when consent is unavailable. A device
cannot learn of remote withdrawal while disconnected; health processing is
disabled when the listener reports a cache-only state. Existing Firestore
on-disk caches and system backups require a separately reviewed retention
and migration plan. Audit events contain identifiers and action metadata,
and retain their existing retention configuration.

Deploy the callable and matching Firestore rules together before releasing
the client. Verify App Check and the callable in a staging project. The
controller must review the policy text, lawful bases for unrelated purposes,
retention/TTL, historic records, age requirements and backup handling with
a qualified privacy specialist. This implementation does not establish
legal compliance or a new legal basis.

## References

- [NASEM Dietary Reference Intakes for Energy (2023)](https://www.nationalacademies.org/read/26818)
- [NASEM AMDR description](https://www.ncbi.nlm.nih.gov/books/NBK610333/)
- [USDA nutrient reference and energy conversions](https://www.nal.usda.gov/programs/fnic)
- [NHS weight loss guidance](https://www.nhs.uk/better-health/lose-weight/calorie-counting/)
- [NHS healthy weight gain](https://www.nhs.uk/live-well/healthy-weight/managing-your-weight/healthy-ways-to-gain-weight/)
- [NICE low-energy diets](https://www.nice.org.uk/guidance/ng246/chapter/Physical-activity-and-diet)
- [NHS vegan diet](https://www.nhs.uk/live-well/eat-well/how-to-eat-a-balanced-diet/the-vegan-diet/)
- [NHS vegetarian diet](https://www.nhs.uk/live-well/eat-well/how-to-eat-a-balanced-diet/the-vegetarian-diet/)
- [NHS gluten-free guidance](https://www.cuh.nhs.uk/patient-information/iron-and-coeliac-disease/)
- [EDPB lawful processing guidance](https://www.edpb.europa.eu/sme/be-compliant/process-personal-data-lawfully_en)
- [GDPR](https://eur-lex.europa.eu/eli/reg/2016/679/oj/eng/)
