/// Default call-script wording. Every SAY block is editable during a call and
/// the edit is kept for the whole team (organizations.scripts[key]).
/// Placeholders: {name} = how to address the lead, {caller} = your first name.
const defaultScripts = <String, String>{
  // Cold call
  'cold.opening': '“Hello, Doctor. {caller} this side from MedCortico. Is this a good time to talk about Online OPD?”',
  'cold.opening.enquiry':
      '“Hello, Doctor. {caller} this side from MedCortico. We received your query about setting up an Online OPD. Is this a good time to talk about it?”',
  'cold.callback': '“No problem, Doctor. When would be a good time to call you back?”',
  'cold.opd':
      '“Okay, Doctor. We basically set up Online OPDs for doctors. It gives you an online address where patients can visit, view your available slots and book appointments. Depending on the setup, patients can also make payments and access teleconsultations.”',
  'cold.contentmate': '“Great, Doctor. We also have ContentMate, which may be useful when you start creating content. I\'ll share the link with you.”',
  'cold.offline': '“Understood, Doctor. We can also help with the digital setup of your offline clinic.”',

  // Booked call
  'booked.opening': 'Hi {name}, {caller} this side. Is this a good time to talk?',
  'booked.opening.enquiry':
      'Hi {name}, {caller} this side. We got your contact or query from the Online OPD form you filled out on our website. Is this a good time to talk?',
  'booked.callback': 'Okay, no problem, Doctor. When should I call you back?',
  'booked.specialty': 'What do you practice, Doctor?',
  'booked.city': 'Oh, great. Which city do you practice in?',
  'booked.setup': 'And do you have your own setup?',
  'booked.noSetupIntro':
      'Oh, great. The service that we\'ve built is an Online OPD, with which you essentially get an online address that patients can come to repeatedly to see your available slots, make payments, and do teleconsultations.\n\nIt works especially well if you have an online presence. You must have seen a lot of doctors these days making content. Do you also do that?',
  'booked.content': 'Do you also do that?',
  'booked.existingContent': 'Oh, great. Do you also make content?',
  'booked.duration': 'Great! Since how long have you been creating content?',
  'booked.existingDuration': 'Oh, great! Since how long have you been creating content?',
  'booked.followers': 'And how many followers do you have?',
  'booked.conversionQ': 'And do you get any consultation conversions from your content?',
  'booked.conversion':
      'Great, Doctor. This is exactly where an Online OPD excels. If a patient discovers you at 3 AM, when their intent to consult you is highest, they should be able to book an appointment and pay frictionlessly rather than having to wait for your clinic to open. That\'s what we help you do. We make the process of converting someone who discovers you online into an actual patient much easier.\n\nSo, Doctor, is this something you might be interested in? If you\'d like, we can set it up for you.',
  'booked.existingConversion':
      'This is exactly where we excel. With this, we can help you convert your online followers into actual patients.\n\nAnd since you already have an offline setup, we can include a website page for you and an offline booking system for free as part of the offering.\n\nSo, Doctor, is this something you\'d be interested in? If you\'d like, we can set it up for you, or we can arrange a demo first.',
  'booked.noContentPlan': 'Are you planning to start creating content?',
  'booked.contentMate':
      'Ah, great. So, honestly, an Online OPD might not be the best thing for you right now, and I don\'t want to sell you any bullshit service that you won\'t benefit from.\n\nIf you\'re planning to start creating content, we have another app called ContentMate, which might be useful for you. I\'ll share that with you. And when you start building your online presence, you can always text me and we can talk about the Online OPD again.',
  'booked.noContentEnd':
      'Understandable, Doctor. If you do consider building an online presence in the future, just let me know. We can have a conversation again whenever it makes sense for you.',
  'booked.existingNoContent':
      'Oh, so the service works best, honestly, if you\'re making content, already have an audience, and want to help those people book appointments, pay online, and access teleconsultations.\n\nBut if you\'re interested, we can also make custom webpages for your clinic and your existing setup, including a booking page, payment portal, and everything needed for that digital setup.\n\nWould you be interested in that?',
};

String scriptTemplate(String key, Map<String, dynamic> custom) {
  final c = custom[key];
  return c is String ? c : (defaultScripts[key] ?? '');
}

String fillScript(String text, {required String name, required String caller}) => text.replaceAll('{name}', name).replaceAll('{caller}', caller);

/// Turn the edited, filled-in text back into a reusable template.
String normalizeScript(String text, {required String name, required String caller}) {
  var t = text;
  if (name.length >= 3) t = t.split(name).join('{name}');
  if (caller.length >= 3) t = t.split(caller).join('{caller}');
  return t;
}
