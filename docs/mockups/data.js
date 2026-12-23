/* One invented story, used by every screen, so the numbers agree. Miles and pounds. */
const DATA = {
  // Runs as [minutes, effort 1-10]
  quality: [[10, 3], ...Array.from({ length: 11 }, (_, i) => [2, i % 2 ? 3 : 8]), [10, 3]],
  easy: [[41, 3]],
  long: [[70, 4]],
  // Lifts: exercises, each with sets as [role, weight, reps]
  liftA: [
    [['wu', 45, 5], ['wu', 75, 5], ['wu', 110, 3], ['wu', 150, 2], ['top', 185, 5], ['back', 165, 8], ['back', 165, 8]],
    [['wu', 45, 5], ['wu', 85, 3], ['wu', 115, 2], ['work', 145, 5], ['work', 145, 5], ['work', 145, 5]],
    [['wu', 50, 5], ['wu', 75, 3], ['work', 100, 10], ['work', 100, 10], ['work', 100, 9]],
    [['wu', 45, 5], ['wu', 70, 3], ['work', 90, 12], ['work', 90, 12], ['work', 90, 12]],
  ],
  liftB: [
    [['wu', 45, 5], ['wu', 65, 3], ['wu', 90, 2], ['work', 110, 10], ['work', 110, 10], ['work', 110, 10]],
    [['wu', 50, 5], ['wu', 75, 3], ['work', 100, 9], ['work', 100, 9], ['work', 100, 8]],
    [['wu', 12.5, 5], ['wu', 20, 3], ['work', 25, 10], ['work', 25, 10], ['work', 25, 9]],
  ],
  // Recovery score, 14 nights to Tuesday, March 9
  recovery: [['Feb 24', 72], ['Feb 25', 66], ['Feb 26', 58], ['Feb 27', 49], ['Feb 28', 70], ['Mar 1', 75], ['Mar 2', 68], ['Mar 3', 61], ['Mar 4', 44], ['Mar 5', 71], ['Mar 6', 78], ['Mar 7', 69], ['Mar 8', 63], ['Mar 9', 81]],
  // Weekly running miles, weeks starting Monday
  weeks: [['Feb 1', 9], ['Feb 8', 12.25], ['Feb 15', 13], ['Feb 22', 11.75], ['Mar 1', 13.5], ['Mar 8', 14]],
  // Left knee: date, worst during the run, next morning
  knee: [['Feb 2', 3, 2], ['Feb 4', 3, 2], ['Feb 7', 4, 2], ['Feb 9', 3, 2], ['Feb 11', 2, 1], ['Feb 14', 3, 2], ['Feb 16', 2, 1], ['Feb 18', 2, 1], ['Feb 21', 2, 2], ['Feb 23', 2, 1], ['Feb 25', 1, 1], ['Feb 28', 2, 1], ['Mar 2', 2, 1], ['Mar 4', 1, 1], ['Mar 7', 2, 1]],
  // Front squat top sets: date, day number from Dec 16, weight, reps, kind
  squat: [['Dec 16', 0, 155, 5, 'ok'], ['Dec 23', 7, 160, 5, 'ok'], ['Jan 6', 21, 165, 5, 'ok'], ['Jan 13', 28, 170, 4, 'miss'], ['Jan 20', 35, 170, 5, 'ok'], ['Jan 29', 44, 175, 5, 'ok'], ['Feb 10', 56, 180, 4, 'miss'], ['Feb 17', 63, 160, 5, 'light'], ['Mar 3', 77, 180, 5, 'ok']],
  // Build-up to a 10K on June 27: week start, miles, longest run, phase. Long runs keep to the 5% cap, rounded down
  build: [['Mar 8', 14, 6.25, 'b'], ['Mar 15', 14.5, 6.5, 'b'], ['Mar 22', 11, 4.5, 'c'], ['Mar 29', 15.25, 6.75, 'b'], ['Apr 5', 16, 7, 'b'], ['Apr 12', 12, 4.75, 'c'], ['Apr 19', 17, 7.25, 'b'], ['Apr 26', 17.75, 7.5, 'b'], ['May 3', 13.25, 5.25, 'c'], ['May 10', 18.75, 7.75, 'b'], ['May 17', 19.5, 8, 'b'], ['May 24', 14.75, 5.5, 'c'], ['May 31', 20.5, 8.25, 'b'], ['Jun 7', 21.5, 8.5, 'b'], ['Jun 14', 21.75, 8.5, 'b'], ['Jun 21', 13, 6.2, 't']],
};
