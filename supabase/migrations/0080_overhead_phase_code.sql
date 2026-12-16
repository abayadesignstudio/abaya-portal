-- Overhead as a phase: time on a project that isn't part of a contract phase (see 0081).
alter type public.phase_code add value if not exists 'OH';
