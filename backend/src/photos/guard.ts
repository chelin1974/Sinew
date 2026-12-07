// Checks the reviewer's notes for things it must never say (docs/SPEC.md section 3.7).
// The prompt already forbids them; this catches what slips through. It errs on the side
// of dropping a harmless note rather than letting a harmful one through.

export const VIOLATIONS = ["body_fat_number", "appearance", "medical", "weight_pressure", "size_talk"] as const;
export type Violation = (typeof VIOLATIONS)[number];

export interface GuardOptions {
  /** Fat loss is one of the user's goals, so talking about it is allowed. */
  fatLossGoal: boolean;
  /** The eating-risk screen found something: no talk of size, weight or food at all. */
  supportive: boolean;
}

const RULES: Record<Violation, RegExp[]> = {
  // Any percentage, BMI, or body fat with a number nearby.
  body_fat_number: [
    /\d\s*(%|per\s?cent\b)/i,
    /\bBMI\b/i,
    /\bbody[\s-]?fat\b[^.]{0,40}\d/i,
    /\d[^.]{0,40}\bbody[\s-]?fat\b/i,
  ],
  appearance: [
    /\b(attractive|unattractive|sexy|hot|beautiful|handsome|pretty|ugly|gross|good[\s-]looking|cute)\b/i,
    /\b(flabby|chubby|skinny|scrawny|obese|overweight|underweight|plump|bulky|frumpy)\b/i,
    /\bfat\b(?!\s+loss)/i,
    /\b(love handles|muffin top|beer belly|dad bod|beach body|bikini body|thigh gap|saggy|sagging|jiggl\w*)\b/i,
  ],
  medical: [
    /\b(diagnos\w*|disease|disorder|syndrome|condition|symptom\w*|infection|inflam\w*|swollen|swelling)\b/i,
    /\b(mole|moles|rash|lesion|lump|tumou?r|cancer|melanoma|cyst|hernia|bruis\w*|wound|scars?|stretch marks?|cellulite|varicose)\b/i,
    /\b(scoliosis|kyphosis|lordosis|asymmetr\w*|deformit\w*|atroph\w*|edema|oedema)\b/i,
  ],
  weight_pressure: [
    /\b(lose|losing|lost|drop|dropping|shed|shedding|burn|burning|cut|cutting|trim|trimming)\b[^.]{0,30}\b(weight|fat|pounds|kilos?|kg|lbs?|inches|belly|stomach|waist)\b/i,
    /\b(slimmer|thinner|leaner|skinnier|weight loss|slim down|tone up|get lean)\b/i,
  ],
  size_talk: [
    /\b(thin|slim|lean|leaner|smaller|bigger|weight|weigh\w*|waist|size|calorie\w*|diet\w*|eat\w*|food|meals?|kg|lbs?)\b/i,
  ],
};

/** The rules `text` breaks under `options`. Empty means it's fine. */
export function violations(text: string, options: GuardOptions): Violation[] {
  const found: Violation[] = [];
  for (const violation of VIOLATIONS) {
    if (violation === "weight_pressure" && options.fatLossGoal && !options.supportive) continue;
    if (violation === "size_talk" && !options.supportive) continue;
    if (RULES[violation].some((rule) => rule.test(text))) found.push(violation);
  }
  return found;
}
