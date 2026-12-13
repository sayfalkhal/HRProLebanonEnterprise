INSERT INTO hr.company(code,name_ar,name_en,name_fr) VALUES
  ('SYNTH_A','شركة تدريب ألف','Training Company A','Société de formation A'),
  ('SYNTH_B','شركة تدريب باء','Training Company B','Société de formation B')
ON CONFLICT (code) DO NOTHING;
