-- RISE migration 005: subject grades, curriculum scope and teacher eligibility.
-- Depends on migrations 001-004. These definitions are proposed and require a
-- database/API deployment and runtime validation before use.
ALTER TABLE public.subjects
  ADD COLUMN category TEXT NOT NULL DEFAULT '',
  ADD COLUMN curriculum_notes TEXT NOT NULL DEFAULT '';

CREATE TABLE public.subject_class_levels (
  subject_id UUID NOT NULL REFERENCES public.subjects(id) ON DELETE CASCADE,
  class_level_id UUID NOT NULL REFERENCES public.class_levels(id),
  PRIMARY KEY (subject_id, class_level_id)
);
CREATE TABLE public.subject_syllabuses (
  subject_id UUID NOT NULL REFERENCES public.subjects(id) ON DELETE CASCADE,
  syllabus_id UUID NOT NULL REFERENCES public.syllabuses(id),
  curriculum_notes TEXT NOT NULL DEFAULT '',
  PRIMARY KEY (subject_id, syllabus_id)
);
-- A teacher is eligible for a subject/class combination only when both the
-- teacher-subject and teacher-class mappings exist. Syllabus mapping remains
-- independently configurable in teacher_syllabuses.
CREATE TABLE public.teacher_subject_class_levels (
  teacher_id UUID NOT NULL,
  subject_id UUID NOT NULL,
  class_level_id UUID NOT NULL,
  PRIMARY KEY (teacher_id, subject_id, class_level_id),
  FOREIGN KEY (teacher_id, subject_id)
    REFERENCES public.teacher_subjects(teacher_id, subject_id) ON DELETE CASCADE,
  FOREIGN KEY (teacher_id, class_level_id)
    REFERENCES public.teacher_class_levels(teacher_id, class_level_id) ON DELETE CASCADE
);

ALTER TABLE public.subject_class_levels ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subject_syllabuses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.teacher_subject_class_levels ENABLE ROW LEVEL SECURITY;

CREATE POLICY subject_class_scope_read ON public.subject_class_levels FOR SELECT TO anon, authenticated
  USING (EXISTS (SELECT 1 FROM public.subjects s WHERE s.id = subject_id AND s.active)
    AND EXISTS (SELECT 1 FROM public.class_levels c WHERE c.id = class_level_id AND c.active));
CREATE POLICY subject_class_scope_admin_write ON public.subject_class_levels FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY subject_syllabus_scope_read ON public.subject_syllabuses FOR SELECT TO anon, authenticated
  USING (EXISTS (SELECT 1 FROM public.subjects s WHERE s.id = subject_id AND s.active)
    AND EXISTS (SELECT 1 FROM public.syllabuses y WHERE y.id = syllabus_id AND y.active));
CREATE POLICY subject_syllabus_scope_admin_write ON public.subject_syllabuses FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY teacher_subject_class_self_or_admin_read ON public.teacher_subject_class_levels FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id());
CREATE POLICY teacher_subject_class_admin_write ON public.teacher_subject_class_levels FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());

-- Keep the database foundation closed to direct browser table access until
-- reviewed API routes/RPCs are implemented, as in migrations 001-004.
REVOKE ALL ON TABLE public.subject_class_levels, public.subject_syllabuses,
  public.teacher_subject_class_levels FROM anon, authenticated;
