import { initI18n } from '../data/i18n';
import { initBenchmarks, initRecallRing, initReveal, initShowcaseFilter } from './effects';
import { initWaitlist } from './waitlist';

initReveal();
initShowcaseFilter();
initBenchmarks();
initRecallRing();
initWaitlist();
initI18n();
