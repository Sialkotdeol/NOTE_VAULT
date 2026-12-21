// Handwriting exercise: printed prompts with a ruled line under each for the
// user to copy in their own hand. The writing (pen strokes) plus the known
// prompt text per line is what a handwriting AI needs to learn a style.
import 'handwriting.dart';
import 'models.dart';

const exerciseTitle = 'Handwriting exercise';

/// Pages of prompts. Each line fits one ruled line when written at a normal size.
const exercisePages = <(String, List<String>)>[
  (
    'Every letter, many times',
    [
      'The quick brown fox jumps over the lazy dog.',
      'Pack my box with five dozen liquor jugs.',
      'How vexingly quick daft zebras jump!',
      'Sphinx of black quartz, judge my vow.',
      'The five boxing wizards jump quickly.',
      'Jackdaws love my big sphinx of quartz.',
      'Waltz, bad nymph, for quick jigs vex.',
      'Bright vixens jump; dozy fowl quack.',
      'Quick zephyrs blow, vexing daft Jim.',
      'Five quacking zephyrs jolt my wax bed.',
      'A wizard\'s job is to vex chumps quickly.',
      'Just keep examining every low bid quoted.',
    ],
  ),
  (
    'Everyday words and joins',
    [
      'There is something on the table for you.',
      'I think we should meet again at nine.',
      'She sells sea shells by the sea shore.',
      'The weather was better than we hoped.',
      'Remember to bring the green bottle.',
      'Running, swimming and cooking all day.',
      'It is interesting how often it rains.',
      'Please send the report before Friday.',
      'What would you like to do this evening?',
      'Learning new things is never a waste.',
      'Our neighbour is moving out in June.',
      'Every question has more than one answer.',
      'Notes are only useful if you read them.',
    ],
  ),
  (
    'Capitals, numbers and notes',
    [
      'A B C D E F G H I J K L M',
      'N O P Q R S T U V W X Y Z',
      'abcdefghijklm nopqrstuvwxyz',
      '0 1 2 3 4 5 6 7 8 9',
      'Meeting: Tue 14 March, 3:45 pm (Room 2B)',
      'Call Dr. Kapoor at 98765-43210 today!',
      'Buy: milk, eggs, bread & 2 kg rice.',
      'Total = 1,250.75 - 18% tax = ?',
      'Q1 sales rose 27%; Q2 fell by 9%.',
      'Yes, no, maybe... it\'s John\'s idea.',
      'Visit London, Paris, Oslo and Zurich.',
      'Every Sunday I go for a run at 6:30.',
      'Xavier, Yusuf and Olga joined in 2024.',
    ],
  ),
];

/// Builds the exercise pages: a printed heading, then each prompt printed on
/// one ruled line with the next ruled line left empty for writing.
List<CanvasPage> buildExercisePages() {
  final pages = <CanvasPage>[];
  var n = 0;
  for (var pi = 0; pi < exercisePages.length; pi++) {
    final (heading, lines) = exercisePages[pi];
    final pg = CanvasPage(bg: 'ruled');
    pg.blocks.add(HwBlock(
      id: 'ex-h$pi',
      text: 'Page ${pi + 1} of ${exercisePages.length} · $heading · write each line on the empty line below it',
      x: ruleMargin + 18,
      y: 56,
      size: 22,
      w: pageW - ruleMargin - 80,
      lh: 34,
      seed: 0,
      color: '#5b6170',
      typed: true,
    ));
    for (var i = 0; i < lines.length; i++) {
      final base = ruleTop + (2 * i + 1) * ruleGap; // prompt sits on this rule
      pg.blocks.add(HwBlock(
        id: 'ex-${n++}',
        text: lines[i],
        x: ruleMargin + 18,
        y: base - ruleGap * 0.72,
        size: 25,
        w: pageW - ruleMargin - 80,
        lh: ruleGap,
        seed: 0,
        color: '#9aa0ad',
        typed: true,
      ));
    }
    pages.add(pg);
  }
  return pages;
}
