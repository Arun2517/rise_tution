(() => {
  const menu = document.querySelector('.menu-toggle');
  const links = document.querySelector('.nav-links');
  const config = window.RISE_CONFIG || {};

  function closeMenu() {
    menu.classList.remove('active');
    links.classList.remove('open');
    menu.setAttribute('aria-expanded', 'false');
    menu.setAttribute('aria-label', 'Open menu');
  }

  menu.addEventListener('click', () => {
    const open = menu.getAttribute('aria-expanded') !== 'true';
    menu.classList.toggle('active', open);
    links.classList.toggle('open', open);
    menu.setAttribute('aria-expanded', String(open));
    menu.setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
  });
  links.querySelectorAll('a').forEach(link => link.addEventListener('click', closeMenu));
  document.addEventListener('keydown', event => {
    if (event.key === 'Escape') closeMenu();
  });

  const symbols = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', '1', '2', '3', '4', '5', '6', '7', '8', '9', '+', '−', '×', '÷', '=', '%', 'π', '√', '∑', '∞', 'α', 'β', 'γ', '@', '#', '&'];
  document.querySelectorAll('.watermarks').forEach((layer, layerIndex) => {
    const selection = layerIndex ? symbols.slice(8, 25) : symbols;
    selection.forEach((symbol, index) => {
      const mark = document.createElement('span');
      mark.className = 'watermark';
      mark.textContent = symbol;
      mark.style.setProperty('--top', `${4 + (index * 37 % 87)}%`);
      mark.style.setProperty('--left', `${2 + (index * 53 % 94)}%`);
      mark.style.setProperty('--size', `${17 + (index * 11 % 34)}px`);
      mark.style.setProperty('--duration', `${13 + (index * 7 % 19)}s`);
      mark.style.setProperty('--delay', `${-index * 1.8}s`);
      mark.style.setProperty('--dx', `${(index % 2 ? 1 : -1) * (10 + index * 7 % 30)}px`);
      mark.style.setProperty('--dy', `${(index % 3 ? 1 : -1) * (15 + index * 5 % 34)}px`);
      mark.style.setProperty('--blur', index % 5 === 0 ? '1px' : '0px');
      mark.style.setProperty('--wm-color', index % 4 === 0 ? '#f5a000' : index % 3 === 0 ? '#8ca9d8' : '#173b78');
      layer.append(mark);
    });
  });

  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  const revealItems = document.querySelectorAll('.reveal');
  if ('IntersectionObserver' in window && !reducedMotion) {
    const observer = new IntersectionObserver(entries => {
      entries.forEach(entry => {
        if (entry.isIntersecting) {
          entry.target.classList.add('visible');
          observer.unobserve(entry.target);
        }
      });
    }, { threshold: 0.12 });
    revealItems.forEach(item => observer.observe(item));
  } else {
    revealItems.forEach(item => item.classList.add('visible'));
  }

  document.querySelectorAll('.class-card .text-link').forEach(link => {
    link.addEventListener('click', () => {
      const select = document.querySelector('[name="class"]');
      const value = link.dataset.class;
      const option = [...select.options].find(item => item.text === value || item.value === value);
      if (option) select.value = option.value || option.text;
    });
  });

  document.querySelectorAll('[data-programme]').forEach(link => {
    link.addEventListener('click', () => {
      const select = document.querySelector('[name="programme"]');
      if (select) select.value = link.dataset.programme;
    });
  });

  document.querySelectorAll('.faq-list details').forEach(detail => {
    detail.addEventListener('toggle', () => {
      if (detail.open) {
        document.querySelectorAll('.faq-list details').forEach(other => {
          if (other !== detail) other.open = false;
        });
      }
    });
  });

  const whatsapp = document.querySelector('.whatsapp-link');
  const email = document.querySelector('.email-link');
  const phone = document.querySelector('.phone-link');
  const whatsappNumber = (config.whatsappPhone || '').replace(/\D/g, '');
  if (whatsappNumber && whatsapp) {
    const message = 'Hello RISE Online Tuition! I would like to enquire about your tuition programmes. Please share the details.';
    const whatsappUrl = `https://wa.me/${whatsappNumber}?text=${encodeURIComponent(message)}`;
    whatsapp.href = whatsappUrl;
    whatsapp.target = '_blank';
    whatsapp.rel = 'noopener noreferrer';
    whatsapp.querySelector('b').textContent = 'Enquire on WhatsApp';
    const floatingWhatsapp = document.querySelector('.whatsapp-float');
    if (floatingWhatsapp) {
      floatingWhatsapp.href = whatsappUrl;
      floatingWhatsapp.target = '_blank';
      floatingWhatsapp.rel = 'noopener noreferrer';
    }
  }
  if (config.email) {
    email.href = `mailto:${config.email}`;
    email.querySelector('b').textContent = config.email;
  }
  const contactPhone = String(config.contactPhone || '').replace(/[^+\d]/g, '');
  if (contactPhone && phone) {
    phone.href = `tel:${contactPhone}`;
  }

  const form = document.querySelector('#enquiry-form');
  const feedback = form.querySelector('.form-feedback');
  form.addEventListener('submit', async event => {
    event.preventDefault();
    const fields = [...form.querySelectorAll('input, select, textarea')];
    let firstInvalid = null;
    fields.forEach(field => {
      const isValid = field.name === 'phone'
        ? field.checkValidity() && field.value.replace(/\D/g, '').length >= 7
        : field.checkValidity();
      field.classList.toggle('invalid', !isValid);
      if (!isValid && !firstInvalid) firstInvalid = field;
    });
    if (firstInvalid) {
      feedback.textContent = 'Please check the highlighted fields. Add a valid phone number and complete the required details.';
      feedback.classList.add('error');
      firstInvalid.focus();
      return;
    }

    const values = new FormData(form);
    const selectedSubjects = values.getAll('subjects');
    const otherSubjects = String(values.get('otherSubjects') || '').split(',').map(value => value.trim()).filter(Boolean);
    const programme = String(values.get('programme') || 'Regular School Tuition').trim();
    const subjects = [...new Set([...selectedSubjects, ...otherSubjects])];
    if (!subjects.length && programme === 'RISE AI Future Programme') subjects.push('AI Future Programme');
    if (!subjects.length) {
      const subjectFieldset = form.querySelector('.subject-fieldset');
      subjectFieldset.classList.add('invalid');
      feedback.textContent = 'Please choose at least one subject or programme area.';
      feedback.classList.add('error');
      subjectFieldset.querySelector('input').focus();
      return;
    }
    const payload = {
      parentName: String(values.get('parent') || '').trim(),
      parentPhone: String(values.get('phone') || '').trim(),
      parentEmail: String(values.get('email') || '').trim(),
      studentName: String(values.get('student') || '').trim(),
      classLevel: String(values.get('class') || '').trim(),
      syllabus: String(values.get('syllabus') || '').trim(),
      programme,
      subjects,
      preferredTimings: String(values.get('preferredTimings') || '').trim(),
      learningRequirements: String(values.get('message') || '').trim(),
      source: 'website'
    };

    feedback.classList.remove('error');
    if (config.enquiryApiUrl) {
      const submitButton = form.querySelector('[type="submit"]');
      submitButton.disabled = true;
      feedback.textContent = 'Sending your enquiry…';
      try {
        const response = await fetch(config.enquiryApiUrl, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(payload)
        });
        const result = await response.json().catch(() => ({}));
        if (!response.ok) throw new Error(result.message || 'The enquiry could not be submitted.');
        if (!result.reference) throw new Error('The enquiry service did not return a reference number.');
        feedback.textContent = `Thank you. Your enquiry reference is ${result.reference}. RISE will follow up using your contact details.`;
        form.reset();
      } catch (error) {
        feedback.textContent = `${error.message} Your form details are still here; please try again or use a configured contact option.`;
        feedback.classList.add('error');
      } finally {
        submitButton.disabled = false;
      }
      return;
    }

    const draftReference = `RISE-DRAFT-${Date.now().toString(36).toUpperCase()}`;
    const lines = [
      'Free demo enquiry for RISE Online Tuition',
      `Draft reference (not yet registered): ${draftReference}`,
      `Parent / guardian: ${payload.parentName}`,
      `Student: ${payload.studentName || 'Not provided'}`,
      `Class: ${payload.classLevel}`,
      `Syllabus: ${payload.syllabus || 'Not provided'}`,
      `Programme interest: ${payload.programme || 'Not provided'}`,
      `Phone: ${payload.parentPhone}`,
      `Email: ${payload.parentEmail || 'Not provided'}`,
      `Subjects: ${subjects.join(', ') || 'Not provided'}`,
      `Preferred timings: ${payload.preferredTimings || 'Not provided'}`,
      `Learning requirements: ${payload.learningRequirements || 'Not provided'}`
    ];
    const message = lines.join('\n');
    if (whatsappNumber) {
      feedback.textContent = `Opening WhatsApp with draft ${draftReference}. Review and send the message there.`;
      window.open(`https://wa.me/${whatsappNumber}?text=${encodeURIComponent(message)}`, '_blank', 'noopener');
    } else if (config.email) {
      feedback.textContent = `Opening an email draft (${draftReference}). Review and send the message there.`;
      window.location.href = `mailto:${config.email}?subject=${encodeURIComponent('RISE tuition enquiry')}&body=${encodeURIComponent(message)}`;
    } else {
      feedback.textContent = `Your details are valid, but RISE contact details are not configured yet. Draft ${draftReference} has not been registered or sent.`;
    }
  });
  form.querySelectorAll('input, select, textarea').forEach(field => {
    const clearFieldError = () => {
      field.classList.remove('invalid');
      if (field.name === 'subjects' || field.name === 'otherSubjects') form.querySelector('.subject-fieldset').classList.remove('invalid');
    };
    field.addEventListener('input', clearFieldError);
    field.addEventListener('change', clearFieldError);
  });

  const mobileDemo = document.querySelector('.mobile-demo');
  const contact = document.querySelector('#contact');
  if ('IntersectionObserver' in window && mobileDemo) {
    const contactObserver = new IntersectionObserver(([entry]) => {
      mobileDemo.classList.toggle('is-hidden', entry.isIntersecting);
    }, { threshold: 0.12 });
    contactObserver.observe(contact);
  }
  document.querySelector('#year').textContent = new Date().getFullYear();
})();
